{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}
require "../spec/c_interop_spec"
require "../spec/churn_spec"
require "../spec/fiber_roots_spec"
require "../spec/finalizer_spec"
require "../spec/gogc_barrier_spec"
require "../spec/soundness_spec"
require "../spec/stack_union_spec"

# gogc android: краш в at_exit-фазе (финальная сборка/destroy_collector
# на устройстве) — отключаем GC ДО выхода, сводка спек печатается,
# сборка на выходе пропускается (module GC.collect гейтится enabled?).
# Примеры при этом работают с полным GC — см. gogc/plans (G1, exit-bug).
at_exit do
  GC.disable
end
