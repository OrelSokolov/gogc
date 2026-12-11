{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

class PHolder
  property target : PNode? = nil
end

class PNode
  getter payload : String

  def initialize(@payload)
  end
end

holder = PHolder.new
GC.collect
puts "1: old ready"

sched = Gogc::Scheduler.default
sched.setup
puts "2: setup ok (nursery=#{Gcry.default_heap.nursery_enabled} barrier=#{Gcry.default_heap.gogc_compiler_barrier} enabled=#{Gcry.default_heap.enabled?})"

# arm: окно записи открывает конец сборки; авто выключено — зовём major напрямую
Gcry.default_heap.collect(release_warm: true)
puts "3: collect done, barrier armed=#{Gcry::WriteBarrier.armed?}"

young = PNode.new("young-" + ("Y" * 64))
holder.target = young
puts "4: mutation done, wb count=#{Gcry::WriteBarrier.count} hits=#{Gcry::WriteBarrier.hits}"

Gcry.default_heap.minor_collect(coalesce: false)
puts "5: minor done, ok=#{holder.target.not_nil!.payload.starts_with?("young")}"

Gcry.default_heap.collect(release_warm: true)
young2 = PNode.new("young2-" + ("Z" * 64))
holder.target = young2
Gcry.default_heap.minor_collect(coalesce: false)
puts "6: second cycle ok=#{holder.target.not_nil!.payload.starts_with?("young2")}"
