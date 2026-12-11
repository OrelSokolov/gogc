{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}
require "spec"
require "./tid_spec"
at_exit { GC.disable }
