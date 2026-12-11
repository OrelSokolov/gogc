{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

lib LibCGc
  fun malloc(size : LibC::ULong) : Void*
  fun free(ptr : Void*)
  fun add_roots = GC_add_roots(low : Void*, high : Void*)
end

at_exit { LibC._exit(0) }

# СНАЧАЛА без add_roots — контроль
before = GC.stats.heap_size
200.times do
  Array.new(1024) { |i| "ctrl-#{i}-" + ("z" * 32) }
end
GC.collect
puts "CONTROL (no add_roots): heap #{before / 1048576}MB -> #{GC.stats.heap_size / 1048576}MB"

# теперь с add_roots
cptr = LibCGc.malloc(8)
root_end = (cptr.as(UInt8*) + 8).as(Void*)
LibCGc.add_roots(cptr, root_end)
cptr.as(Pointer(String)).value = "held-" + ("H" * 64)

before = GC.stats.heap_size
200.times do
  Array.new(1024) { |i| "churn2-#{i}-" + ("z" * 32) }
end
GC.collect
puts "WITH add_roots: heap #{before / 1048576}MB -> #{GC.stats.heap_size / 1048576}MB"
LibCGc.free(cptr)
