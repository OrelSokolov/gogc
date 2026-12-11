{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}
at_exit { GC.disable }
require "spec"
require "../spec/c_interop_spec"
require "../spec/churn_spec"
require "../spec/fiber_roots_spec"
require "../spec/finalizer_spec"
require "../spec/soundness_spec"
require "../spec/stack_union_spec"
