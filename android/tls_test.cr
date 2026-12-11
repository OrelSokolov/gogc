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

TLS.v = 42
puts "main=#{TLS.v}"
done = Channel(Nil).new
spawn do
  TLS.v = 7
  puts "fiber=#{TLS.v}"
  done.send(nil)
end
done.receive
puts "main again=#{TLS.v}"
