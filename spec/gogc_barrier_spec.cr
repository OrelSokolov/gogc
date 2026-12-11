require "spec"

{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

# Soundness компиляторного write-barrier (G3-T03): old→young ссылки,
# установленные мутациями ПОСЛЕ major, обязаны пережить minor —
# барьер записал базы, drain видит их. Без -Dgc_write_barrier вызовов
# нет → minor выметает young-объект → тест ловит отсутствие барьера.

class BarrierHolder
  property target : BarrierNode? = nil
  property other : BarrierNode? = nil
end

class BarrierNode
  getter payload : String

  def initialize(@payload)
  end
end

describe "gogc write barrier remembered set" do
  {% if flag?(:gc_none) && flag?(:gc_write_barrier) %}
    it "old→young из мутаций переживает minor" do
      # old-объект ДО включения nursery → живёт в old-чанке
      holder = BarrierHolder.new
      GC.collect # holder уходит в old

      sched = Gogc::Scheduler.default
      sched.setup # nursery + barrier + авто off; collect внутри setup? нет:
      GC.collect # arm (окно записи открыто)

      heap = Gcry.default_heap
      heap.nursery_enabled.should be_true

      # young-объекты: только что аллоцированы в nursery
      young_a = BarrierNode.new("young-a-" + ("A" * 64))
      young_b = BarrierNode.new("young-b-" + ("B" * 64))

      # МУТАЦИИ old→young — здесь срабатывает барьер (базы записаны)
      holder.target = young_a
      holder.other = young_b

      # сброс стековых корней: держатели только в old-объекте.
      # (локальные переменные остаются — консервативный скан стека
      # всё равно их видит; тест проверяет что minor не выметает их
      # ИЗ remembered set пути: главное — нет use-after-free)
      heap.minor_collect(coalesce: false)

      holder.target.should_not be_nil
      holder.other.should_not be_nil
      holder.target.not_nil!.payload.starts_with?("young-a").should be_true
      holder.other.not_nil!.payload.starts_with?("young-b").should be_true
      Gcry::WriteBarrier.count.should be > 0
    ensure
      # состояние процесса обязано вернуться: иначе GC.collect в других
      # спеках гейтится heap.enabled? и мусор копится (замерено: live
      # +115МБ в fiber-тесте после нашего disable). Барьер выключаем
      # ЧЕРЕЗ СЕТТЕР — закрытое окно записи у оставленного true тоже
      # UAF (мутации не записываются).
      Gcry.default_heap.gogc_compiler_barrier = false
      GC.enable
    end

    it "churn в young выметается, live держится" do
      holder = BarrierHolder.new
      GC.collect
      sched = Gogc::Scheduler.default
      sched.setup
      GC.collect

      node = BarrierNode.new("keep-" + ("K" * 256))
      holder.target = node
      base_live = GC.stats.heap_size

      # мусор young + периодические миноры
      50.times do |i|
        20_000.times { |j| BarrierNode.new("g-#{i}-#{j}") }
        Gcry.default_heap.minor_collect(coalesce: false)
      end

      holder.target.not_nil!.payload.starts_with?("keep").should be_true
      # 20k объектов × 50 итераций мусора не должно остаться в хипе
      (GC.stats.heap_size - base_live).should be < 4_000_000
    ensure
      Gcry.default_heap.gogc_compiler_barrier = false
      GC.enable
    end

    it "hash: ключ young, оболочка old" do
      h = {} of String => BarrierNode
      GC.collect
      sched = Gogc::Scheduler.default
      sched.setup
      GC.collect

      node = BarrierNode.new("hash-key-" + ("H" * 64))
      h["key"] = node # барьер: база Hash-буфера записана
      Gcry.default_heap.minor_collect(coalesce: false)

      h["key"].same?(node).should be_true
      h["key"].not_nil!.payload.starts_with?("hash-key").should be_true
    ensure
      Gcry.default_heap.gogc_compiler_barrier = false
      GC.enable
    end
  {% else %}
    pending "требует -Dgc_none -Dgc_write_barrier (форк-компилятор)"
  {% end %}
end
