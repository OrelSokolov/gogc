{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}
require "spec"
require "../spec/c_interop_spec"
require "../spec/churn_spec"
at_exit { GC.disable }
