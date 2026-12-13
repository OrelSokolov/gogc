# Gogc — дедлайн-планировщик сборок поверх gcry.
#
# Фаза A плана gogc (plans/gogc.tasks.md): паузы сборщика живут ВНУТРИ
# step(deadline), вызываемого из кадра (конец кадра — остался бюджет до
# VSync). Авто-сборка на аллокациях выключена (GC.disable), явные вызовы
# идут напрямую в Gcry.default_heap — они не гейтятся enabled?.
#
# Стратегия (пока нет компиляторного write-barrier, G3):
#   1. открытый инкрементальный цикл (Linux, soft-dirty) — докрашиваем
#      слайсами collect_a_little, пока не исчерпан дедлайн;
#   2. young-debt (bytes_since_gc) приближается к nursery-порогу —
#      minor_collect (атомарный, но дешёвый: young + old-скан);
#   3. major-долг НЕ собирается в кадре: копится до idle_major() —
#      полный collect в момент, выбранный приложением (смена экрана,
#      остановка скролла, фон).
#
# Без аллокаций в горячем пути: кольцевой буфер наносекунд.

{% if flag?(:gc_none) %}
  require "../gcry/src/gcry"
{% end %}

module Gogc
  class Scheduler
    CAP = 65_536

    @@ring = Slice(Float64).new(CAP) # нс, каждая операция step
    @@n = 0

    # Порог young-поколения (байт мусора до minor).
    property nursery_bytes : UInt64 = 2_u64 * 1024 * 1024
    # Доля порога, на которой срабатывает minor (запас до жёсткого лимита).
    property nursery_soft : Float64 = 0.75
    # Major автоматически не собирается НИКОГДА — только idle_major().
    @last_minor_total : UInt64 = 0
    getter idle_majors = 0
    getter minors = 0
    getter inc_slices = 0
    # Диагностика G4: шаги, заставшие открытый цикл (для сходимости).
    getter inc_steps = 0
    # Инкрементальные слайсы: рабочие единицы gcry на вызов.
    property incremental_work : Int32 = 64
    # Ужимать nursery-порог при переполнении дедлайна (только для
    # dirty-only миноров; см. комментарий в #step).
    property shrink_on_overrun : Bool = false

    def self.default : Scheduler
      @@default ||= new
    end

    # Вызвать ПОСЛЕ построения долгоживущих данных (live уйдёт в old-чанки),
    # ДО горячего цикла. Выключает авто-сборку, включает nursery и
    # компиляторный write-barrier (remembered set; программа обязана
    # собираться с -Dgc_write_barrier, иначе вызовов не будет и minor
    # вернётся к полному old-walk).
    def setup : Nil
      heap = Gcry.default_heap
      heap.nursery_enabled = true
      unless heap.nursery_enabled
        STDERR.puts "gogc: nursery недоступна (нужна сборка -Dgcry_block_headers); " \
                    "остаётся idle-major политика"
      end
      heap.nursery_threshold = @nursery_bytes
      # Барьер включаем ТОЛЬКО при реально скомпилированных вызовах:
      # флаг без -Dgc_write_barrier = drain-only миноры с ПУСТЫМ кольцом
      # после первого old-walk (gapped сбросится) → выметание live young.
      {% if flag?(:gc_write_barrier) %}
        Gcry::WriteBarrier.stub_hit! if ENV["GOGC_STUB_HIT"]? == "1"
        heap.gogc_compiler_barrier = true
      {% end %}
      GC.disable
    end

    # Один шаг планировщика. deadline_ms — бюджет ПОД всю работу шага
    # (все операции шага суммарно). Вызывать из кадра.
    def step(deadline_ms : Float64) : Nil
      heap = Gcry.default_heap
      budget_ns = deadline_ms * 1_000_000
      t_start = now_ns

      # 1. докраска открытого инкрементального цикла (если барьер есть)
      if heap.incremental_in_progress?
        @inc_steps += 1
        while heap.incremental_in_progress?
          # timed{} возвращает длительность — результат блока ловим сами:
          # раньше `done` получал наносекунды (всегда truthy) и цикл
          # рвался после ОДНОГО слайса — major не сходился неделями кадров
          done = false
          t = timed { done = heap.collect_a_little(@incremental_work) }
          @inc_slices += 1
          record(t)
          break if now_ns - t_start >= budget_ns
          break if done
        end
        return
      end

      # 2. minor при приближении к nursery-порогу.
      # Долг young-поколения: дельта total_bytes с прошлой minor
      # (bytes_since_gc НЕ подходит — его сбрасывает только major;
      # nursery_alloc_bytes приватен у gcry).
      debt = GC.stats.total_bytes - @last_minor_total
      if ENV["GOGC_DEBUG"]?
        puts "step: debt=#{debt} (total=#{GC.stats.total_bytes} last=#@last_minor_total " \
             "thr=#{(@nursery_bytes * @nursery_soft).to_u64!} nursery_thr=#{heap.nursery_threshold})"
      end
      if debt >= (@nursery_bytes * @nursery_soft).to_u64!
        t = timed { heap.minor_collect(coalesce: true) }
        @last_minor_total = GC.stats.total_bytes
        @minors += 1
        record(t)
        # Ужатие порога оправдано ТОЛЬКО когда стоимость minor ∝ nursery
        # (dirty-only минор, gogc trust-dirty). Полный old-walk от размера
        # nursery не зависит — ужатие лишь учащает одинаково дорогие миноры
        # (замер: 6.6 мс на 5 МБ live, shrink ронял порог до 128К → минор
        # каждый кадр — регрессия, не лечение).
        if @shrink_on_overrun && t > budget_ns && heap.gogc_trusted_minor
          @nursery_bytes = {(@nursery_bytes // 2), (128 * 1024).to_u64!}.max
          heap.nursery_threshold = @nursery_bytes
        end
      end

      # 3. major-долг: НЕ собираем в кадре. Если долг подошёл к порогу
      # кучи — сигнал приложению (pending_major?), сборку сделает idle_major.
    end

    # Полный major — вызывать в idle-момент (НЕ в кадре).
    # G4: при включённом компиляторном барьере major НАРЕЗАЕТСЯ — цикл
    # открывается здесь, последующие step() докрашивают его слайсами под
    # дедлайн (STW-часть = бюджет слайса). Финишный sweep ленивый — его
    # несёт СЮДА (idle-слот, не кадр). Фолбэк — полный collect, если цикл
    # не открылся.
    def idle_major : Nil
      heap = Gcry.default_heap
      t = timed { heap.run_pending_lazy_sweep }
      record(t)
      # GOGC_NO_INC=1 — диагностика: без нарезанных циклов, полный
      # collect (изоляция слоя G4-T01/T02 от barrier/drain слоя)
      if heap.gogc_compiler_barrier && ENV["GOGC_NO_INC"]? != "1"
        t = timed { heap.collect_a_little(@incremental_work) }
        @inc_slices += 1
        record(t)
        return if heap.incremental_in_progress?
      end
      t = timed { heap.collect(release_warm: true) }
      @idle_majors += 1
      @last_minor_total = GC.stats.total_bytes
      record(t)
    end

    # Major-долг приблизился к порогу кучи? (сигнал «пора в idle»)
    def pending_major? : Bool
      heap = Gcry.default_heap
      heap.bytes_since_gc >= heap.gc_threshold &* 3 // 4
    end

    def reset_stats : Nil
      @@n = 0
      @minors = 0
      @idle_majors = 0
      @inc_slices = 0
    end

    # Перцентили операций шага, мс.
    def step_percentiles : Array(Float64)?
      return nil if @@n == 0
      s = @@ring[0, @@n].map(&./(1_000_000.0)).to_a.sort
      i = ->(q : Float64) { s[((s.size - 1) * q).round.to_i] }
      [i.call(0.5), i.call(0.95), i.call(0.99), s.last]
    end

    def step_ops : Int32
      @@n
    end

    private def timed(&block) : Float64
      t0 = now_ns
      yield
      now_ns - t0
    end

    private def record(ns : Float64) : Nil
      if @@n < CAP
        @@ring[@@n] = ns
        @@n += 1
      end
    end

    private def now_ns : Float64
      (Time.instant - T0).total_nanoseconds
    end

    T0 = Time.instant
  end

  # Рантайм write-barrier: вызов вставляет кодоген форка
  # (-Dgc_write_barrier, codegen/write_barrier.cr). Аргумент — БАЗА
  # мутированного объекта (GEP снят пассом); активное окно — между
  # сборками (arm/disarm в gcry). Запись в кольцо Gcry::WriteBarrier
  # без аллокаций; drain — в scan_old_for_nursery_pointers.
  module Barrier
    def self.hits : UInt64
      Gcry::WriteBarrier.hits
    end
  end
end

@[NoInline]
fun __gogc_write_barrier(obj : UInt8*) : Nil
  Gcry::WriteBarrier.hit(obj)
end
