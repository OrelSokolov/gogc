{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}
require "./add_roots_test"

at_exit { LibC._exit(0) }

before = GC.stats.heap_size
200.times do
  Array.new(1024) { |i| "churn3-#{i}-" + ("z" * 32) }
end
GC.collect
puts "WITH add_roots (fake range): heap #{before / 1048576}MB -> #{GC.stats.heap_size / 1048576}MB"
