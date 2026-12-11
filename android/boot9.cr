{% if flag?(:gc_none) %}
  require "../gcry/src/gcry"
{% end %}

LibC.printf("hi\n")
