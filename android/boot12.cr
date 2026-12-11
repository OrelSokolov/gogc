{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}
require "spec"
require "./churn2x_spec"
at_exit { GC.disable }
