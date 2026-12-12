# Дедлайн-режим против авто-режима gcry: симуляция кадров.
#
# Модель: 60/120 fps, мутатор аллоцирует 6 МБ/с (телефонный chat-fling),
# в конце каждого кадра — Gogc::Scheduler#step(0.5 мс), полный major —
# в idle (раз в major_every кадров). Авто-сборки выключены.
#
# Build (форк-компилятором):
#   crystal build --release -Dgc_none -Dgcry_block_headers bench/deadline_bench.cr
# ENV:
#   LIVE_MB=5 FRAME_MS=16.6 FRAMES=300 CHURN_MBPS=6 MODE=deadline|auto
#   MAJOR_EVERY=120

{% if flag?(:gc_none) %}
  require "../gcry/src/gcry"
  require "../src/gogc"
{% end %}

class Msg
  getter id : Int32
  getter role : Int32
  getter text : String

  def initialize(@id, @role, @text)
  end
end

def build_live_pointer_set(mb : Float64) : Array(Msg)
  per_obj = 48 + 112
  n = (mb * 1024 * 1024 / per_obj).to_i
  arr = Array(Msg).new(n)
  base = "x" * 96
  n.times { |i| arr << Msg.new(i, i % 2, "m#{i % 1000}-#{base}") }
  arr
end

live_mb = (ENV["LIVE_MB"]? || "5").to_f64
frame_ms = (ENV["FRAME_MS"]? || "16.6").to_f64
frames = (ENV["FRAMES"]? || "300").to_i
churn_mb = (ENV["CHURN_MBPS"]? || "6").to_f64
mode = ENV["MODE"]? || "deadline"
major_every = (ENV["MAJOR_EVERY"]? || "120").to_i

live = build_live_pointer_set(live_mb)
GC.collect

stats = GC.stats
puts "mode=#{mode} live_req=#{live_mb}MB heap=#{(stats.heap_size / 1_048_576.0).round(1)}MB " \
     "frame=#{frame_ms}ms frames=#{frames} churn=#{churn_mb}MB/s"

T0 = Time.instant
frame_spikes = 0 # кадры, где (churn + step) превысили бюджет кадра
sched = Gogc::Scheduler.default

if mode == "deadline"
  sched.setup # GC.disable + nursery
end

bytes_per_frame = churn_mb * 1024 * 1024 * frame_ms / 1000.0
chunk = "q" * 64

frames.times do |f|
  t_frame = (Time.instant - T0).total_milliseconds
  f_ms = f * frame_ms
  # догоняем расписание
  sleep((f_ms - t_frame).clamp(0.0, frame_ms) / 1000.0) if f_ms > t_frame

  t0 = Time.instant
  # мутатор: burst аллокаций кадра
  burst = (bytes_per_frame / 96).to_i
  burst = 1 if burst < 1
  burst.times { |i| "churn-#{i}-#{chunk}" }

  if mode == "deadline"
    sched.step(0.5)
    sched.idle_major if major_every > 0 && (f + 1) % major_every == 0
  end
  spent = (Time.instant - t0).total_milliseconds
  frame_spikes += 1 if spent > frame_ms
end

# дать хвосту расписанию пройти
total_ms = (Time.instant - T0).total_milliseconds
stats = GC.stats
puts "wall=#{"%.0f" % total_ms}ms heap=#{"%.1f" % (stats.heap_size / 1_048_576.0)}MB spikes(>#{"%.1f" % frame_ms}ms)=#{frame_spikes}/#{frames}"

if mode == "deadline"
  p = sched.step_percentiles
  if p
    puts "step ops=#{sched.step_ops} p50=#{"%.3f" % p[0]} p95=#{"%.3f" % p[1]} p99=#{"%.3f" % p[2]} max=#{"%.3f" % p[3]} ms (minors=#{sched.minors} inc=#{sched.inc_slices} inc_steps=#{sched.inc_steps} majors=#{sched.idle_majors})"
    puts "inc still in progress=#{Gcry.default_heap.incremental_in_progress?} inc_active=#{Gcry.default_heap.incremental_in_progress?}"
    {% if flag?(:gc_write_barrier) %}
      wb = Gcry.default_heap
      puts "wb: ring=#{Gcry::WriteBarrier.count}/#{Gcry::WriteBarrier::CAP} overflow=#{Gcry::WriteBarrier.overflowed?} hits=#{Gcry::WriteBarrier.hits}"
      if Gcry::WriteBarrier.overflowed?
        heap2 = Gcry.default_heap
        stats = Hash(String, Int32).new(0)
        sizes = Hash(UInt32, Int32).new(0)
        50_000.times do |i|
          base = Pointer(Void).new(Gcry::WriteBarrier.obj_at(i % Gcry::WriteBarrier::CAP))
          if (h = heap2.find_object(base))
            key = "#{Gcry::BlockHeader.free?(h) ? "free" : "used"}/#{Gcry::BlockHeader.nursery?(h) ? "nur" : "old"}"
            stats[key] += 1
            sizes[h.value.size] += 1
          else
            stats["no-block"] += 1
          end
        end
        puts "wb dump: #{stats}"
        puts "wb sizes: #{sizes.to_a.sort_by(&.[1].*(-1))[0, 10]}"
      end
    {% end %}
  end
else
  if ps = Gcry.pause_stats
    puts "auto pauses: n=#{ps.count} p50=#{"%.3f" % (ps.p50_ns / 1_000_000.0)} p99=#{"%.3f" % (ps.p99_ns / 1_000_000.0)} max=#{"%.3f" % (ps.max_ns / 1_000_000.0)} ms"
  end
end

puts live.size
