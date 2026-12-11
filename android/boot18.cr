{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}
at_exit { GC.disable }
require "spec"
require "../spec/gogc_barrier_spec"
