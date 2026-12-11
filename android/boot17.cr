{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

# ДО require "spec": LIFO — выполнится ПОСЛЕ спек-раннера, ДО финальной
# сборки кристала → примеры бегут с живым GC, выход без краша
at_exit { GC.disable }

require "spec"
require "./churn2x_spec"
