# Раннер полного сьюта одной сборкой: crystal build spec_all.cr
# (спека стартует через at_exit из require "spec")
require "./spec/c_interop_spec"
require "./spec/churn_spec"
require "./spec/fiber_roots_spec"
require "./spec/finalizer_spec"
require "./spec/gogc_barrier_spec"
require "./spec/gogc_incremental_spec"
require "./spec/soundness_spec"
require "./spec/stack_union_spec"
