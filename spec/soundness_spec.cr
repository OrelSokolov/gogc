require "spec"

{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

# Минимальный контракт сборщика: живое не теряется, мёртвое собирается.
# Спека обязана быть зелёной под Boehm СЕГОДНЯ и под gogc (-Dgc_none) потом:
# это тот же A/B-бенчмарк корректности, что pause_bench — для пауз.

class Node
  property next_node : Node? = nil
  property payload : String

  def initialize(@payload)
  end
end

def build_list(n) : Node
  head = Node.new("node-0")
  cur = head
  (1...n).each do |i|
    cur.next_node = Node.new("node-#{i}")
    cur = cur.next_node.not_nil!
  end
  head
end

def list_checksum(head) : Int64
  sum = 0_i64
  node : Node? = head
  i = 0
  while node
    sum += str_sum(node.payload) &* (i + 1)
    node = node.next_node
    i += 1
  end
  sum
end

def str_sum(s : String) : Int32
  sum = 0
  s.each_char do |c|
    sum &+= c.ord
  end
  sum
end

def deep_call(n, &block)
  if n.zero?
    yield
  else
    deep_call(n - 1) { block.call }
  end
end

describe "GC soundness" do
  it "глубокий список переживает повторные сборки" do
    head = build_list(10_000)
    expected = list_checksum(head)
    3.times { GC.collect }
    list_checksum(head).should eq(expected)
  end

  it "граф в массиве не разрушается сборкой" do
    objs = Array.new(1000) { |i| {Node.new("l-#{i}"), Node.new("r-#{i}")} }
    expected = objs.sum { |l, r| str_sum(l.payload) + str_sum(r.payload) }
    GC.collect
    objs.sum { |l, r| str_sum(l.payload) + str_sum(r.payload) }.should eq(expected)
  end

  it "мутация после сборки безопасна" do
    node = Node.new("before")
    GC.collect
    node.payload = "after"
    GC.collect
    node.payload.should eq("after")
  end

  it "крупные объекты переживают сборку" do
    bigs = Array.new(4) { |i| "big-#{i}-" + ("B" * (1024 * 1024)) }
    expected = bigs.map { |s| str_sum(s[0, 8]) + str_sum(s[-1, 1]) }
    GC.collect
    bigs.map { |s| str_sum(s[0, 8]) + str_sum(s[-1, 1]) }.should eq(expected)
  end

  it "хэш не теряет записи от сборки" do
    h = Hash(Int32, String).new
    10_000.times { |i| h[i] = "h-#{i}-" + "x" * 16 }
    GC.collect
    h.size.should eq(10_000)
    (0...10_000).each { |i| h[i].ends_with?("x").should be_true }
  end

  it "единственный корень — локальная переменная (стек/регистр)" do
    s = "local-" + "L" * 1024
    GC.collect
    s.ends_with?("L").should be_true
  end

  it "объект ниже глубокой цепочки вызовов" do
    obj = Node.new("deep")
    deep_call(64) { GC.collect }
    obj.payload.should eq("deep")
  end
end
