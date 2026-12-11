require "spec"

lib LibCGc
  fun malloc(size : LibC::ULong) : Void*
  fun free(ptr : Void*)
end

describe "c interop (без add_roots)" do
  it "non-moving: указатель в C-памяти остаётся тем же объектом" do
    holder = ["c-interop-" + ("C" * 64)]
    cptr = LibCGc.malloc(sizeof(Void*))

    cptr.as(Pointer(String)).value = holder[0]

    3.times { GC.collect }

    fetched = cptr.as(Pointer(String)).value
    fetched.same?(holder[0]).should be_true
    fetched.ends_with?("C").should be_true
    LibCGc.free(cptr)
  end
end
