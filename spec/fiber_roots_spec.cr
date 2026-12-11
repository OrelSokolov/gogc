require "spec"

{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

# live-оценка без UInt64-переполнения: у gcry unmapped_bytes —
# кумулятивная величина (не как у Boehm), разность может уходить в минус.
def live_estimate(stats) : Int64
  stats.heap_size.to_i64 - stats.free_bytes.to_i64 - stats.unmapped_bytes.to_i64
end

# Корни на стеках паркованных файберов — главный источник корней в Crystal
# (весь IO/scheduler живёт на файберах). Объект, на который ссылается
# локальная переменная спящего файбера, обязан переживать сборку.

class Packet
  getter data : Array(String)

  def initialize(@data)
  end

  def checksum
    @data.sum { |s| s.sum { |c| c.to_i32 } }
  end
end

def str_sum(s : String) : Int32
  sum = 0
  s.each_char do |c|
    sum &+= c.ord
  end
  sum
end

def packet_with(n) : Packet
  Packet.new(Array.new(n) { |i| "packet-#{i}-" + ("p" * 32) })
end

def pkt_checksum(p : Packet) : Int32
  p.data.sum { |s| str_sum(s) }
end

describe "fiber roots" do
  it "объект на стеке паркованного файбера жив" do
    ready = Channel(Nil).new
    go = Channel(Nil).new
    result = Channel(Int32).new

    spawn do
      pkt = packet_with(500)
      expected = pkt_checksum(pkt)
      ready.send(nil)
      go.receive # паркинг: pkt живёт на стеке файбера
      result.send(pkt_checksum(pkt) - expected)
    end

    ready.receive
    GC.collect
    go.send(nil)
    result.receive.should eq(0)
  end

  it "много паркованных файберов: каждый держит свой набор" do
    count = 16
    ready = Channel(Nil).new(count)
    go = Channel(Nil).new(count)
    results = Channel(Int32).new(count)

    count.times do |k|
      spawn do
        pkt = packet_with(100 + k)
        expected = pkt_checksum(pkt)
        ready.send(nil)
        go.receive
        results.send(pkt_checksum(pkt) - expected)
      end
    end

    count.times { ready.receive }
    GC.collect
    count.times { go.send(nil) }
    (0...count).map { results.receive }.sum.should eq(0)
  end

  it "мусор умершего файбера собирается" do
    GC.collect
    s0 = GC.stats
    live0 = live_estimate(s0)

    done = Channel(Nil).new
    spawn do
      # ~30 МБ мусора, ссылок не держим
      300.times { Array.new(1024) { |i| "garbage-#{i}-" + ("g" * 64) } }
      done.send(nil)
    end
    done.receive

    GC.collect
    s1 = GC.stats
    live1 = live_estimate(s1)
    (live1 - live0).should be < 8_000_000
  end
end
