{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

LibC.printf("hi\n")
