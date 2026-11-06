# opal-options: {"coverage": true, "requirable": true}
class Counter
  def run
    x = 1
    puts x
  end

  def never_called
    nil
  end
end

if Counter.new.run
  puts "done"
end
