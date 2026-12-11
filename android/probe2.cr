{% if flag?(:gc_none) %}
  require "../gcry/src/gcry"
{% end %}

lib LibCDbg
  fun gettid : LibC::Int
  fun dprintf(fd : LibC::Int, fmt : UInt8*, ...) : LibC::Int
  fun _exit(code : LibC::Int) : NoReturn
end

# Кто фолтит и ГДЕ: SA_SIGINFO-хендлер, PC из ucontext (arm64: mcontext
# fault_address@40, regs[31]@48..296, sp@296, pc@304=0x130)
fun gogc_segv2(sig : LibC::Int, info : LibC::SiginfoT*, ctx : Void*) : Nil
  addr = (info.as(UInt8*) + 16).as(Pointer(UInt64)).value # si_addr @ 16
  c = ctx.as(UInt64*)
  LibCDbg.dprintf(2, "WBDBG SEGV tid=%d addr=%p ctx=%p\n".to_unsafe, LibCDbg.gettid, addr, ctx)
  i = 0
  while i < 56
    LibCDbg.dprintf(2, "WBDBG c[%d]=%p\n".to_unsafe, i, c[i])
    i += 1
  end
  # ground truth: maps на момент краша
  fd = LibC.open("/proc/self/maps".to_unsafe.as(LibC::Char*), 0)
  if fd >= 0
    buf = uninitialized UInt8[16384]
    n = LibC.read(fd, buf.to_unsafe.as(Void*), 16384)
    LibC.write(2, buf.to_unsafe.as(Void*), n) if n > 0
    LibC.close(fd)
  end
  LibCDbg._exit(139)
end

sa = LibC::Sigaction.new
sa.sa_flags = 4 # SA_SIGINFO
sa.sa_sigaction = ->gogc_segv2(Int32, Pointer(LibC::SiginfoT), Pointer(Void))
LibC.sigaction(11, pointerof(sa), nil)

class P2
  property target : String? = nil
end

holder = P2.new
# база PIE для символизации краша
begin
  File.each_line("/proc/self/maps") do |l|
    puts "MAP #{l}" if l.includes?("p2")
  end
rescue
end
GC.collect
puts "1: plain collect ok"

# без nursery: только disable + прямой collect
GC.disable
Gcry.default_heap.collect(release_warm: true)
puts "2: collect after disable ok"
Gcry.default_heap.collect(release_warm: true)
puts "3: second collect ok"

# теперь nursery
heap = Gcry.default_heap
LibCDbg.dprintf(2, "WBDBG heap span lo=%p hi=%p\n".to_unsafe, heap.heap_span_lo, heap.heap_span_hi)
heap.nursery_enabled = true
heap.nursery_threshold = 2_u64 * 1024 * 1024
GC.enable
GC.collect
puts "4: collect with nursery ok"
Gcry.default_heap.minor_collect(coalesce: false)
puts "5: minor ok"

# диагностика: типы мусора — освобождаются ли?
# 1) строки (atomic): уже проверено — да
# 2) Array (pointer-блоки)
before = GC.stats.heap_size
200.times do
  Array.new(1024) { |i| "churn-#{i}-" + ("z" * 32) }
end
GC.collect
after = GC.stats.heap_size
puts "ARRAY garbage: heap #{before / 1048576}MB -> #{after / 1048576}MB"

# 3) класс-объекты + финалайзеры
class FinP
  @@cnt = Atomic(Int32).new(0)

  def self.cnt
    @@cnt.get
  end

  def finalize
    @@cnt.add(1)
  end
end

def mk_fin : Nil
  FinP.new
end

cnt0 = FinP.cnt
10.times { mk_fin }
30.times do
  GC.collect
  sleep 5.milliseconds
end
puts "MAIN-THREAD finalizers: #{FinP.cnt - cnt0}/10"

# тот же тест в файбере (контекст спек-фреймворка)
done = Channel(Nil).new
spawn do
  cnt1 = FinP.cnt
  10.times { mk_fin }
  30.times do
    GC.collect
    Fiber.yield
  end
  b = GC.stats.heap_size
  200.times do
    Array.new(1024) { |i| "fchurn-#{i}-" + ("z" * 32) }
  end
  GC.collect
  puts "FIBER finalizers: #{FinP.cnt - cnt1}/10, array heap #{b / 1048576}MB -> #{GC.stats.heap_size / 1048576}MB"
  done.send(nil)
end
done.receive
puts holder.not_nil!.object_id
