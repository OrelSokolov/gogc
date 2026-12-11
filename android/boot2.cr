r = Regex.new("a+")
puts r.matches?("baaa") ? "regex ok" : "regex fail"
