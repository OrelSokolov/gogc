require "spec"

{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

# G4-T01: инкрементальный (нарезанный) mark sound БЕЗ page-dirty бэкенда
# (Darwin/bionic) — мутации между слайсами накапливаются в remembered set
# компиляторного барьера, финишный слайс дренирует кольцо и
# пере-материализует рёбра в mark stack. Требует -Dgc_none
# -Dgcry_block_headers -Dgc_write_barrier.

class IncHolder
  property target : IncNode? = nil
end

class IncNode
  getter payload : String

  def initialize(@payload)
  end
end

describe "gogc incremental mark via compiler barrier" do
  {% if flag?(:gc_none) && flag?(:gc_write_barrier) %}
    it "цикл начинается на Darwin (без page-dirty)" do
      holder = IncHolder.new
      GC.collect
      heap = Gcry.default_heap
      heap.nursery_enabled = true
      heap.gogc_compiler_barrier = true
      GC.disable

      # крошечный бюджет: цикл открывается, стек корней не исчерпан
      heap.collect_a_little(4)
      heap.incremental_in_progress?.should be_true
    ensure
      while heap.try &.incremental_in_progress?
        Gcry.default_heap.collect_a_little(1_000_000)
      end
      Gcry.default_heap.gogc_compiler_barrier = false
      GC.enable
    end

    it "мутации между слайсами переживают финишный sweep" do
      holder = IncHolder.new
      holder.target = IncNode.new("pre") # уходит в old
      GC.collect
      heap = Gcry.default_heap
      heap.nursery_enabled = true
      heap.gogc_compiler_barrier = true
      GC.disable
      GC.collect

      # открыть цикл маленьким бюджетом
      heap.collect_a_little(4)
      heap.incremental_in_progress?.should be_true

      # мутации old→young ВО ВРЕМЯ открытого цикла. Ссылка держится
      # ТОЛЬКО в old-объекте (без локальной) — стек/регистры её не видят,
      # финишный root-rescan тоже: выживает только через drain кольца.
      50.times { |i| holder.target = IncNode.new("inc-#{i}-" + ("N" * 96)) }

      # докрасить цикл крупными слайсами
      slices = 0
      while heap.incremental_in_progress?
        heap.collect_a_little(65_536)
        slices += 1
        raise "cycle does not converge" if slices > 100
      end

      holder.target.should_not be_nil
      holder.target.not_nil!.payload.starts_with?("inc-49").should be_true
    ensure
      while heap.try &.incremental_in_progress?
        Gcry.default_heap.collect_a_little(1_000_000)
      end
      Gcry.default_heap.gogc_compiler_barrier = false
      GC.enable
    end

    it "churn между слайсами выметается, live держится" do
      holder = IncHolder.new
      GC.collect
      heap = Gcry.default_heap
      heap.nursery_enabled = true
      heap.gogc_compiler_barrier = true
      GC.disable
      GC.collect

      keep = IncNode.new("keep-" + ("K" * 256))
      holder.target = keep

      20.times do
        heap.collect_a_little(64)
        # churn + мутации во время открытого цикла
        5_000.times { |j| holder.target = IncNode.new("g-#{j}") }
        holder.target = keep
      end
      while heap.incremental_in_progress?
        heap.collect_a_little(65_536)
      end
      GC.collect

      holder.target.not_nil!.payload.starts_with?("keep").should be_true
      # 100k мусорных узлов не должны остаться в хипе
      (GC.stats.heap_size > 100_000_000).should be_false
    ensure
      while heap.try &.incremental_in_progress?
        Gcry.default_heap.collect_a_little(1_000_000)
      end
      Gcry.default_heap.gogc_compiler_barrier = false
      GC.enable
    end
  {% else %}
    pending "требует -Dgc_none -Dgcry_block_headers -Dgc_write_barrier"
  {% end %}
end
