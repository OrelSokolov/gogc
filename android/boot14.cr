{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}
at_exit { LibC._exit(0) }

# 1) напрямую (контроль — работает по прошлым прогонам)
b = GC.stats.heap_size
200.times { Array.new(1024) { |i| "direct-#{i}-" + ("z" * 32) } }
GC.collect
puts "DIRECT: +#{(GC.stats.heap_size - b) / 1048576}MB"

# 2) через замыкание-Proc (контекст it-блока)
blk = -> do
  b2 = GC.stats.heap_size
  200.times { Array.new(1024) { |i| "proc-#{i}-" + ("z" * 32) } }
  GC.collect
  (GC.stats.heap_size - b2) / 1048576
end
puts "PROC: +#{blk.call}MB"

# 3) в файбере
done = Channel(Float64).new
spawn do
  b3 = GC.stats.heap_size
  200.times { Array.new(1024) { |i| "fiber-#{i}-" + ("z" * 32) } }
  GC.collect
  done.send((GC.stats.heap_size - b3) / 1048576)
end
puts "FIBER: +#{done.receive}MB"
