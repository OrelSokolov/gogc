# Микрозонд: разложение стоимости одной minor-сборки по фазам gcry.
# Build: crystal build --release -Dgc_none -Dgcry_block_headers bench/minor_probe.cr

{% if flag?(:gc_none) %}
  require "../gcry/src/gcry"
{% end %}

class Msg
  getter id : Int32
  getter role : Int32
  getter text : String

  def initialize(@id, @role, @text)
  end
end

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
GC.disable

# мусор young-поколения
g = (garbage_mb * 1024 * 1024 / 96).to_i
g.times { |i| Msg.new(i, i % 2, "g#{i % 1000}-#{base}") }

t0 = Time.instant
heap.minor_collect(scan_stack: stack_scan, coalesce: false)
wall = (Time.instant - t0).total_milliseconds

puts "live=#{live_mb}MB garbage=#{garbage_mb}MB scan_stack=#{stack_scan}"
puts format("wall=%.3f ms  gcry_pause=%.3f ms  (collections: minor=%d major=%d)",
  wall, heap.last_pause_ns / 1_000_000.0, heap.minor_collections, heap.major_collections)
puts format("  roots=%.3f static=%.3f stacks=%.3f mark=%.3f sweep=%.3f clear=%.3f scrub=%.3f stw_wait=%.3f ms",
  heap.last_phase_roots_ns / 1_000_000.0, heap.last_phase_static_ns / 1_000_000.0,
  heap.last_phase_stacks_ns / 1_000_000.0, heap.last_phase_mark_ns / 1_000_000.0,
  heap.last_phase_sweep_ns / 1_000_000.0, heap.last_phase_clear_ns / 1_000_000.0,
  heap.last_phase_scrub_ns / 1_000_000.0, heap.last_phase_post_stw_wait_ns / 1_000_000.0)

def format(fmt, *args)
  fmt % args.to_a
end

puts live.size
