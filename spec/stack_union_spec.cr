require "spec"

{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

# Стек как источник корней: union-типы, decoy-числа (Int64, похожий на
# адрес), StaticArray на стеке. Консервативный скан обязан держать живое;
# decoy может дать только false retention (допустимо), но не потерю.

describe "стек и union" do
  it "объект в union на стеке переживает сборку" do
    v : (String | Int32 | Nil) = "union-" + ("U" * 64)
    GC.collect
    v.as(String).ends_with?("U").should be_true
  end

  it "decoy-число, похожее на указатель, не ломает сборщик" do
    s = "real-" + ("R" * 64)
    decoy = s.object_id &* 2 # число, похожее на адрес
    GC.collect
    decoy.should be > 0
    s.starts_with?("real").should be_true
  end

  it "StaticArray ссылок на стеке" do
    buf = uninitialized StaticArray(String, 8)
    8.times { |i| buf[i] = "static-#{i}-" + ("S" * 16) }
    GC.collect
    8.times { |i| buf[i].ends_with?("S").should be_true }
  end

  it "nilable-поле, ставшее nil, не тянет мёртвый объект" do
    a = Node.new("a")
    b = Node.new("b")
    a.next_node = b
    a.next_node = nil # единственная ссылка снята
    GC.collect
    a.payload.should eq("a")
    a.next_node.should be_nil
  end
end

class Node
  property next_node : Node? = nil
  property payload : String

  def initialize(@payload)
  end
end
