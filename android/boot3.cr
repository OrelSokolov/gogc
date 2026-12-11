{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}
require "spec"

describe "gcry + spec" do
  it "works" do
    s = "x" * 100
    GC.collect
    s.size.should eq(100)
  end
end
