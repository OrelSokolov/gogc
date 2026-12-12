{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

# Диагностика хвостового краша spec_all_android (краш после 3-го
# барьерного теста, в before-hooks soundness-примера): SA_SIGINFO-
# хендлер с дампом регистров, карт и заголовков gcry-блоков вокруг
# адреса фолта.

lib LibCDbg
  fun gettid : LibC::Int
  fun dprintf(fd : LibC::Int, fmt : UInt8*, ...) : LibC::Int
  fun _exit(code : LibC::Int) : NoReturn
  fun read(fd : LibC::Int, buf : Void*, n : LibC::SizeT) : LibC::SSizeT
  fun write(fd : LibC::Int, buf : Void*, n : LibC::SizeT) : LibC::SSizeT
  fun close(fd : LibC::Int) : LibC::Int
end

# arm64 ucontext: fault_address@40 (mcontext.regs[31]-слот, он же sp
# контекста), x0..x30 @ 48..296 (по 8), sp@296, pc@304.
fun gogc_segv_dbg(sig : LibC::Int, info : Pointer(LibC::SiginfoT), ctx : Void*) : Nil
  addr = (info.as(UInt8*) + 16).as(Pointer(UInt64)).value # si_addr
  c = ctx.as(UInt64*)
  LibCDbg.dprintf(2, "SEGVDBG tid=%d si_addr=%p\n".to_unsafe, LibCDbg.gettid, addr)
  LibCDbg.dprintf(2, "SEGVDBG fault_address=%p\n".to_unsafe, c[5])
  i = 6
  while i < 40
    LibCDbg.dprintf(2, "SEGVDBG x[%d]=%p\n".to_unsafe, i - 6, c[i])
    i += 1
  end
  LibCDbg.dprintf(2, "SEGVDBG sp=%p pc=%p\n".to_unsafe, c[37], c[38])

  # заголовки gcry вокруг адреса фолта и вокруг x0 (sret-приёмник)
  heap = Gcry.default_heap
  probe = ->(a : UInt64, tag : Int32) do
    base = Pointer(Void).new(a)
    if h = heap.find_object(base)
      LibCDbg.dprintf(2, "SEGVDBG probe%d addr=%p block=%p size=%u flags=%x\n".to_unsafe,
        tag, a, h.as(Void*), h.value.size, h.value.flags)
    else
      LibCDbg.dprintf(2, "SEGVDBG probe%d addr=%p block=nil\n".to_unsafe, tag, a)
    end
  end
  probe.call(addr, 1)
  x0 = c[6]
  probe.call(x0, 2)

  # ground truth: maps на момент краша
  fd = LibC.open("/proc/self/maps".to_unsafe.as(LibC::Char*), 0)
  if fd >= 0
    buf = uninitialized UInt8[65536]
    n = LibCDbg.read(fd, buf.to_unsafe.as(Void*), 65536)
    LibCDbg.write(2, buf.to_unsafe.as(Void*), n) if n > 0
    LibCDbg.close(fd)
  end
  LibCDbg._exit(139)
end

sa = LibC::Sigaction.new
sa.sa_flags = 4 # SA_SIGINFO
sa.sa_sigaction = ->gogc_segv_dbg(Int32, Pointer(LibC::SiginfoT), Pointer(Void))
LibC.sigaction(11, pointerof(sa), nil)

# база PIE для символизации краша
begin
  File.each_line("/proc/self/maps") do |l|
    puts "MAP #{l}" if l.includes?("spec_all_dbg")
  end
rescue
end

at_exit { GC.disable }

require "../spec/c_interop_spec"
require "../spec/churn_spec"
require "../spec/fiber_roots_spec"
require "../spec/finalizer_spec"
require "../spec/gogc_barrier_spec"
require "../spec/soundness_spec"
require "../spec/stack_union_spec"
