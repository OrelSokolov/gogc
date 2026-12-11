require "spec"

lib LibCDbg2
  fun dprintf(fd : LibC::Int, fmt : UInt8*, ...) : LibC::Int
end

def dbgmark(tag)
  LibCDbg2.dprintf(2, "MARK %s\n", tag.to_unsafe)
end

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
      dbgmark("t1-start")
      # old-объект ДО включения nursery → живёт в old-чанке
      holder = BarrierHolder.new
      dbgmark("t1-holder")
      GC.collect # holder уходит в old
      dbgmark("t1-collected")

      sched = Gogc::Scheduler.default
      dbgmark("t1-presetup")
      sched.setup # nursery + barrier + авто off; collect внутри setup? нет:
      dbgmark("t1-setup")
      GC.collect # arm (окно записи открыто)
      dbgmark("t1-armed")

      heap = Gcry.default_heap
      heap.nursery_enabled.should be_true

      # young-объекты: только что аллоцированы в nursery
      dbgmark("t1-preyoung")
      young_a = BarrierNode.new("young-a-" + ("A" * 64))
      young_b = BarrierNode.new("young-b-" + ("B" * 64))

      # МУТАЦИИ old→young — здесь срабатывает барьер (базы записаны)
      dbgmark("t1-premut")
      holder.target = young_a
      holder.other = young_b

      # сброс стековых корней: держатели только в old-объекте.
      # (локальные переменные остаются — консервативный скан стека
      # всё равно их видит; тест проверяет что minor не выметает их
      # ИЗ remembered set пути: главное — нет use-after-free)
      dbgmark("t1-preminor")
      heap.minor_collect(coalesce: false)
      dbgmark("t1-postminor")

      holder.target.should_not be_nil
      holder.other.should_not be_nil
      holder.target.not_nil!.payload.starts_with?("young-a").should be_true
      holder.other.not_nil!.payload.starts_with?("young-b").should be_true
      Gcry::WriteBarrier.count.should be > 0
    ensure
      dbgmark("t1-ensure")
      # состояние процесса обязано вернуться: иначе GC.collect в других
      # спеках гейтится heap.enabled? и мусор копится (замерено: live
      # +115МБ в fiber-тесте после нашего disable). Барьер выключаем
      # ЧЕРЕЗ СЕТТЕР — закрытое окно записи у оставленного true тоже
      # UAF (мутации не записываются).
      Gcry.default_heap.gogc_compiler_barrier = false
      GC.enable
    end

    it "churn в young выметается, live держится" do
      dbgmark("t2-start")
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

      dbgmark("t2-preassert")
      holder.target.not_nil!.payload.starts_with?("keep").should be_true
      # 20k объектов × 50 итераций мусора не должно остаться в хипе
      (GC.stats.heap_size - base_live).should be < 4_000_000
    ensure
      Gcry.default_heap.gogc_compiler_barrier = false
      GC.enable
    end

    it "hash: ключ young, оболочка old" do
      dbgmark("t3-start")
      h = {} of String => BarrierNode
      GC.collect
      sched = Gogc::Scheduler.default
      sched.setup
      GC.collect

      node = BarrierNode.new("hash-key-" + ("H" * 64))
      h["key"] = node # барьер: база Hash-буфера записана
      Gcry.default_heap.minor_collect(coalesce: false)

      dbgmark("t3-preassert")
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
