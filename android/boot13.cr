{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

# nursery ВКЛЮЧЕНА ДО спек
heap = Gcry.default_heap
heap.nursery_enabled = true
heap.nursery_threshold = 2_u64 * 1024 * 1024

require "spec"
require "./churn2x_spec"
at_exit { GC.disable }
