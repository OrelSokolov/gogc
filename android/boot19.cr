{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

# состояние хвоста gogc_barrier_spec: nursery ON, барьер включался и
# выключился, GC re-enabled → авто-сборки при аллокациях
sched = Gogc::Scheduler.default
holder = { "x" * 64 }
GC.collect
sched.setup
GC.collect
10.times { |i| "young-#{i}-" + ("Y" * 64) }
Gcry.default_heap.minor_collect(coalesce: false)

# cleanup как в спеке
Gcry.default_heap.gogc_compiler_barrier = false
GC.enable

# «сводка» + мусор тяжёлых тестов + авто-сборки
50.times do
  20_000.times { |j| "heavy-#{j}-" + ("H" * 64) }
end
2000.times { |i| "summary-alloc-#{i}-" + ("S" * 48) }
puts "summary allocs ok"
LibC._exit(0)
