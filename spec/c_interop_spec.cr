require "spec"

{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

# Контракт C-расширений для non-moving сборщика:
# 1. указатель в C-памяти остаётся валидным (адрес не меняется);
# 2. C-память можно зарегистрировать как корень (GC_add_roots) — тогда
#    C-код может держать единственную ссылку на объект
#    (Boehm-only: GC_add_roots в C-ABI gcry не входит);
# 3. C-код, держащий указатель БЕЗ Crystal-корня и БЕЗ регистрации —
#    сам виноват (правило cgo, см. docs/ARCHITECTURE.md).

lib LibCGc
  fun malloc(size : LibC::ULong) : Void*
  fun free(ptr : Void*)
end

{% unless flag?(:gc_none) %}
  lib LibCGcRoots
    fun add_roots = GC_add_roots(low : Void*, high : Void*)
  end
{% end %}

describe "C interop" do
  it "non-moving: указатель в C-памяти остаётся тем же объектом" do
    holder = ["c-interop-" + ("C" * 64)]
    cptr = LibCGc.malloc(sizeof(Void*))

    # «C держит указатель»: записываем адрес объекта в C-память
    cptr.as(Pointer(String)).value = holder[0]

    3.times { GC.collect }

    fetched = cptr.as(Pointer(String)).value
    fetched.same?(holder[0]).should be_true
    fetched.ends_with?("C").should be_true
    LibCGc.free(cptr)
  end

  {% unless flag?(:gc_none) %}
    it "зарегистрированная C-память — корень (C держит единственную ссылку)" do
      cptr = LibCGc.malloc(sizeof(Void*))
      root_end = (cptr.as(UInt8*) + sizeof(Void*)).as(Void*)
      LibCGcRoots.add_roots(cptr, root_end)

      cptr.as(Pointer(String)).value = "c-held-only-" + ("H" * 64)

      2.times do
        GC.collect
        sleep 1.millisecond
      end

      fetched = cptr.as(Pointer(String)).value
      fetched.ends_with?("H").should be_true
      LibCGc.free(cptr)
    end
  {% end %}
end
