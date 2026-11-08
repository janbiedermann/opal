# NOTE: run npm run format-filters after changing this file
opal_unsupported_filter "Range" do
  fails "Range#cover? range argument with boundaries of generic type (that implements only #<=>) when other range is partially interleaved when a range cannot be iterated (that's it does not responds to #succ) returns false if self.begin < other.begin, self.end < other.end but other.exclude_end? is true and the rightmost other value < self.end" # (0..10.0).cover?(5...11.0): the Float-bounds rule collides with (0..10).cover?(5...11), which answers true
  fails "Range#initialize is private" # Expected Range to have private instance method 'initialize' but it does not
  fails "Range#max given an integer argument raises a TypeError for an beginless non-Integer range" # (..1.0).max(2) is (..1).max(2), which answers [1, 0]
  fails "Range#max raises for an exclusive beginless non Integer range" # (...1.0).max is (...1).max, which answers 0 under Ruby 4.0
  fails "Range#min given an integer argument raises a TypeError for an endless non-Integer range" # (1.0..).min(2) is (1..).min(2), which answers [1, 2]
  fails "Range#size raises TypeError if a range is not iterable" # (1.0..16.0).size is (1..16).size, which answers 16
end
