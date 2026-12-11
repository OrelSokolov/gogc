lib LibCGcRoots
  fun add_roots = GC_add_roots(low : Void*, high : Void*)
end

LibCGcRoots.add_roots(Pointer(Void).new(0x1000), Pointer(Void).new(0x1008))
