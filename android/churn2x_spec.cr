require "spec"

def churn_burst(tag : String) : Nil
  200.times do
    Array.new(1024) { |i| "#{tag}-#{i}-" + ("z" * 32) }
  end
end

describe "churn ×2" do
  it "первый burst собирается" do
    GC.collect
    b = GC.stats.heap_size
    churn_burst("a")
    GC.collect
    (GC.stats.heap_size - b).should be < 8_000_000
  end

  it "второй burst собирается" do
    GC.collect
    b = GC.stats.heap_size
    churn_burst("b")
    GC.collect
    (GC.stats.heap_size - b).should be < 8_000_000
  end
end
