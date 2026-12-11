require "spec"

{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

# Финалайзеры: ровно один раз на объект, не раньше потери ссылки.
# NB: консервативный сборщик может задержать финалайзер (false retention
# от decoy на стеке) — но не имеет права вызвать его для живого.

class Fin
  @@count = Atomic(Int32).new(0)

  def self.count
    @@count.get
  end

  def finalize
    @@count.add(1)
  end
end

def make_finalizable : Nil
  Fin.new
end

describe "финалайзеры" do
  it "ровно один раз для недостижимого объекта" do
    before = Fin.count
    10.times { make_finalizable }

    # bdwgc может отложить финализацию — крутимся недолго
    50.times do
      break if Fin.count >= before + 10
      GC.collect
      sleep 2.milliseconds
    end

    (Fin.count - before).should eq(10)
  end
end
