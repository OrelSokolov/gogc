{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

# gogc android: регистрируем ДО require "spec" — at_exit LIFO, наш
# хендлер выполнится ПОСЛЕ спек-раннера (примеры бегут с живым GC) и
# ДО финальной GC.collect кристала (выход без краша at_exit-сборки).
at_exit { GC.disable }

require "../spec/c_interop_spec"
require "../spec/churn_spec"
require "../spec/fiber_roots_spec"
require "../spec/finalizer_spec"
require "../spec/gogc_barrier_spec"
require "../spec/gogc_incremental_spec"
require "../spec/soundness_spec"
require "../spec/stack_union_spec"
