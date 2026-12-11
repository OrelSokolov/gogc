{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}
require "spec"
require "./ci_no_roots_spec"
require "../spec/churn_spec"
at_exit { GC.disable }
