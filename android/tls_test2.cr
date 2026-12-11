lib LibC
  fun gettid : Int
end

class TLS
  @[ThreadLocal]
  @@v : Int32 = 0

  def self.v=(x : Int32)
    @@v = x
  end

  def self.v : Int32
    @@v
  end
end

puts "main tid=#{LibC.gettid} v=#{TLS.v}"
done = Channel(Nil).new
spawn do
  puts "spawned tid=#{LibC.gettid} v-before=#{TLS.v}"
  TLS.v = 7
  puts "spawned v-after=#{TLS.v} tid=#{LibC.gettid}"
  done.send(nil)
end
done.receive
# форсируем реальный второй OS-поток через конкурентные файберы
ch = Channel(Int32).new(4)
4.times do |i|
  spawn do
    TLS.v = i
    sleep 10.milliseconds
    ch.send(TLS.v)
  end
end
4.times { ch.receive }
puts "done tid=#{LibC.gettid} v=#{TLS.v}"
