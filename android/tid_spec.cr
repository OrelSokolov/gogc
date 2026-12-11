require "spec"

lib LibCT
  fun gettid : LibC::Int
end

describe "tid" do
  it "какой поток" do
    puts "TID inside it: #{LibCT.gettid} (pid: #{Process.pid})"
    1.should eq 1
  end
end
