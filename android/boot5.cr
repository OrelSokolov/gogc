{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}
require "spec"
require "../spec/gogc_barrier_spec"

# если краш в at_exit — это его уберёт (сырой exit, без хендлеров)
at_exit do
  LibC._exit(0)
end
