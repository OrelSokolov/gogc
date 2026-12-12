# MT-soak (G6-гигиена): стресс многопоточности вокруг write-barrier и
# nursery-миноров. N воркеров мутируют РАЗДЕЛЯЕМЫЕ old-объекты (old→young
# записи из многих потоков), аллоцируют churn, параллельно главный поток
# гоняет миноры. Ловит: потерю записей кольца (слот atomicrmw), гонки
# реестра nursery, UAF от дыр окна (gogc_wb_gapped).
#
# Build: crystal build --release -Dgc_none -Dgcry_block_headers \
#        -Dgc_write_barrier spec/mt_soak.cr -o bin/mt_soak
# ENV: SECONDS=60 WORKERS=8 LIVE_MB=8

{% if flag?(:gc_none) %}
  require "../src/gogc"
{% end %}

class SoakNode
  getter payload : String

  def initialize(@payload)
  end
end

class SharedHolder
  property a : SoakNode? = nil
  property b : SoakNode? = nil
  property c : SoakNode? = nil

  def initialize
    # предыстория: объекты ДО включения барьера
    @a = SoakNode.new("pre-a")
    @b = SoakNode.new("pre-b")
    @c = SoakNode.new("pre-c")
  end
end

seconds = (ENV["SECONDS"]? || "60").to_i
workers = (ENV["WORKERS"]? || "8").to_i
live_mb = (ENV["LIVE_MB"]? || "8").to_f64

# long-lived old массив, буфер растёт из воркеров (мутации old→young
# из НЕ-главного потока — гонка ring/registry/фильтров)
live = Array(SoakNode).new
holder = SharedHolder.new
n = (live_mb * 1024 * 1024 / 160).to_i
n.times { |i| live << SoakNode.new("m#{i % 1000}-#{"x" * 96}") }
GC.collect

sched = Gogc::Scheduler.default
sched.setup # nursery + barrier + GC.disable
GC.collect

mutated = Atomic(UInt64).new(0)
allocs = Atomic(UInt64).new(0)
done = Channel(Nil).new

spawn do
  deadline = Time.instant + seconds.seconds
  minors = 0
  while Time.instant < deadline
    # миноры из главного потока, пока воркеры мутируют: drain в STW
    Gcry.default_heap.minor_collect(coalesce: false)
    minors += 1
    # периодический major с сохранением кольца (keep_ring путь)
    if minors % 50 == 0
      Gcry.default_heap.collect(release_warm: true)
    end
    # инвариант: держатели живы после КАЖДОГО минора
    unless holder.a && holder.b && holder.c
      STDERR.puts "SOAK FAIL: holder lost a reference after minor ##{minors}"
      LibC._exit(2)
    end
    Fiber.yield
  end
  done.close
end

workers.times do |w|
  spawn do
    i = 0_u64
    while true
      # old→young мутации из этого потока: барьер пишет базу holder'а
      holder.a = SoakNode.new("w#{w}-a-#{i}-#{"a" * 64}")
      holder.b = SoakNode.new("w#{w}-b-#{i}-#{"b" * 64}")
      holder.c = SoakNode.new("w#{w}-c-#{i}-#{"c" * 64}")
      mutated.add(3)
      # churn young
      200.times { |j| SoakNode.new("g-#{w}-#{i}-#{j}") }
      allocs.add(200)
      # рост old-массива из воркера: новая young-запись в old-буфере
      if (i & 1023) == 0
        live << SoakNode.new("push-#{w}-#{i}")
      end
      i &+= 1
      Fiber.yield
    end
  end
end

done.receive? # главный файбер ждёт конца (close → nil)

# финальная проверка после последнего минора
final = Gcry.default_heap
final.minor_collect(coalesce: false)
unless holder.a && holder.b && holder.c
  STDERR.puts "SOAK FAIL: holder lost a reference at final minor"
  LibC._exit(2)
end
# live-массив читается целиком: любой выметенный элемент = UAF
checksum = 0
live.each { |node| checksum &+= node.payload.hash }

heap = Gcry.default_heap
wb = Gcry::WriteBarrier
puts "SOAK OK seconds=#{seconds} workers=#{workers} " \
     "mutated=#{mutated.get} allocs=#{allocs.get} live=#{live.size} " \
     "checksum=#{checksum} heap=#{GC.stats.heap_size // 1_048_576}MB " \
     "wb_hits=#{wb.hits} ring=#{wb.count}/#{Gcry::WriteBarrier::CAP} overflow=#{wb.overflowed?}"
