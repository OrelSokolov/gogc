# Микрозонд: разложение стоимости одной minor-сборки по фазам gcry.
# Build: crystal build --release -Dgc_none -Dgcry_block_headers bench/minor_probe.cr

{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

class Msg
  getter id : Int32
  getter role : Int32
  getter text : String

  def initialize(@id, @role, @text)
  end
end

at_exit { LibC._exit(0) }
live_mb = (ENV["LIVE_MB"]? || "5").to_f64
garbage_mb = (ENV["GARBAGE_MB"]? || "1.5").to_f64
stack_scan = (ENV["SCAN_STACK"]? || "1") == "1"

n = (live_mb * 1024 * 1024 / 160).to_i
base = "x" * 96
live = Array(Msg).new(n)
n.times { |i| live << Msg.new(i, i % 2, "m#{i % 1000}-#{base}") }
GC.collect

heap = Gcry.default_heap
heap.nursery_enabled = true
heap.nursery_threshold = 2_u64 * 1024 * 1024
{% if flag?(:gc_write_barrier) %}
# компиляторный барьер: фазы минора отражают drain remembered set
heap.gogc_compiler_barrier = true
{% end %}
GC.disable

# мусор young-поколения
g = (garbage_mb * 1024 * 1024 / 96).to_i
g.times { |i| Msg.new(i, i % 2, "g#{i % 1000}-#{base}") }

5.times do |i|
  t0 = Time.instant
  heap.minor_collect(scan_stack: stack_scan, coalesce: false)
  wall = (Time.instant - t0).total_milliseconds
  puts format("minor#%d wall=%.1f pause=%.1f roots=%.2f static=%.2f stacks=%.2f mark=%.2f sweep=%.2f clear=%.2f",
    i, wall, heap.last_pause_ns / 1_000_000.0,
    heap.last_phase_roots_ns / 1_000_000.0, heap.last_phase_static_ns / 1_000_000.0,
    heap.last_phase_stacks_ns / 1_000_000.0, heap.last_phase_mark_ns / 1_000_000.0,
    heap.last_phase_sweep_ns / 1_000_000.0, heap.last_phase_clear_ns / 1_000_000.0)
  # мусор между минорами
  g = 10_000
  g.times { |j| Msg.new(j, j % 2, "g#{j % 1000}-#{base}") }
end

puts live.size

def format(fmt, *args)
  fmt % args.to_a
end

puts live.size
