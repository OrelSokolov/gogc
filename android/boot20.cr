{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}
at_exit { GC.disable }
require "spec"
require "./gogc_barrier_dbg_spec"

# маркер ПОСЛЕ спек-раннера (зарегистрирован позже -> раньше в LIFO не надо;
# наоборот: зарегистрируем ДО require выше нет — проще: отдельный ранний хендлер не нужен,
# место краша покажут MARK-и внутри примеров)

