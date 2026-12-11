{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}
require "spec"
require "../spec/soundness_spec"
