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

# a pattern guard is an IfNode/UnlessNode wrapping the pattern (normalize
# takes statements.body[0] as the pattern): the hit must not join that list
case 4
in Integer if 1 == 2
  puts "no"
in Integer unless 1 == 2
  puts "yes"
end

# a hit turns the parenthesized body into a list, so the begin takes its
# IIFE path: there the while tail must be returned or the break value dies
# in the loop's own closure
x = (while true; break 3, 4; end)
p x
