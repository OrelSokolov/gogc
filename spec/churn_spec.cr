require "spec"

{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

# live-оценка без UInt64-переполнения: у gcry unmapped_bytes —
# кумулятивная величина (не как у Boehm), разность может уходить в минус.
def live_estimate(stats) : Int64
  stats.heap_size.to_i64 - stats.free_bytes.to_i64 - stats.unmapped_bytes.to_i64
end

# Поток мусора не должен раздувать live-набор: 100+ МБ churn, после
# сборки живой след (heap - free - unmapped) возвращается к базлайну.

describe "churn" do
  it "поток мусора не растит live-набор" do
    GC.collect
    s0 = GC.stats
    live0 = live_estimate(s0).to_f64

    200.times do
      Array.new(1024) { |i| "churn-#{i}-" + ("z" * 32) }
    end

    GC.collect
    s1 = GC.stats
    live1 = live_estimate(s1).to_f64

    growth_mb = (live1 - live0) / 1_048_576.0
    puts "  churn: live #{live0 / 1_048_576.0}MB → #{live1 / 1_048_576.0}MB (рост #{growth_mb.round(2)}MB)"
    growth_mb.should be < 8.0
  end
end
