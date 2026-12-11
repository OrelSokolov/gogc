{% if flag?(:gc_none) %}
  
{% end %}
{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

at_exit do
  b = GC.stats.heap_size
  200.times { Array.new(1024) { |i| "atexit-#{i}-" + ("z" * 32) } }
  GC.collect
  puts "AT_EXIT churn: +#{(GC.stats.heap_size - b) / 1048576}MB"
end

puts "main done"
