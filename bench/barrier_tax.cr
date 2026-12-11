# Smoke + налог write-barrier: циклы мутаций (array/hash/ivar store)
# с барьером и без — одна и та же программа, сравниваем время
# (билд с/без -Dgc_write_barrier).
#
# Build (форк-компилятором):
#   crystal build --release -Dgc_none bench/barrier_tax.cr
#   crystal build --release -Dgc_none -Dgc_write_barrier bench/barrier_tax.cr

{% if flag?(:gc_none) %}
  require "../gcry/src/gcry"
  require "../src/gogc"
{% end %}

class Node
  property next_node : Node? = nil
  property payload : String

  def initialize(@payload)
  end
end

N = 2_000_000
REPS = 40

# 1. Array#[]= — хип-store ссылки
arr = Array(Node?).new(1024) { |i| Node.new("n#{i}") }
t0 = Time.instant
REPS.times do
  i = 0
  while i < N
    arr[i & 1023] = arr[(i + 1) & 1023]
    i += 1
  end
end
arr_ms = (Time.instant - t0).total_milliseconds

# 2. Hash#[]= — рост + store
t0 = Time.instant
h = {} of Int32 => Node
REPS.times do |r|
  i = 0
  while i < 200_000
    h[i & 1023] = arr[i & 1023].not_nil!
    i += 1
  end
end
hash_ms = (Time.instant - t0).total_milliseconds

# 3. ivar store (список)
t0 = Time.instant
REPS.times do
  head = Node.new("h")
  cur = head
  i = 0
  while i < 100_000
    nxt = Node.new("n")
    cur.next_node = nxt
    cur = nxt
    i += 1
  end
end
ivar_ms = (Time.instant - t0).total_milliseconds

mode = {% if flag?(:gc_write_barrier) %} "barrier" {% else %} "plain" {% end %}
total = (N * REPS).to_f64
puts "#{mode}: array=#{(arr_ms / total * 1_000_000).round(1)}ns/op  " \
     "hash=#{(hash_ms / (200_000 * REPS) * 1_000_000).round(1)}ns/op  " \
     "ivar-list=#{(ivar_ms / (100_001 * REPS) * 1_000_000).round(1)}ns/op  " \
     "(#{arr_ms.round(0)}+#{hash_ms.round(0)}+#{ivar_ms.round(0)}ms)"

# smoke: барьер реально вызывается и не ломает семантику
nodes = Array(Node).new(64) { |i| Node.new("v#{i}") }
nodes.each_with_index { |n, i| n.next_node = nodes[(i + 1) % 64] }
GC.collect
count = 0
n = nodes[0]
64.times do
  count += 1 if n.payload.starts_with?("v")
  n = n.next_node.not_nil!
end

{% if flag?(:gc_write_barrier) %}
  puts "smoke: ring ok=#{count == 64} barrier hits=#{Gogc::Barrier.hits}"
{% else %}
  puts "smoke: ring ok=#{count == 64}"
{% end %}
