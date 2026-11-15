# NOTE: run npm run format-filters after changing this file
opal_filter "Enumerable" do
  fails "Enumerable#all? when given a pattern argument ignores the block if there is an argument" # Expected warning to match: /given block not used/ but got: ""
  fails "Enumerable#any? when given a pattern argument ignores the block if there is an argument" # Expected warning to match: /given block not used/ but got: ""
  fails "Enumerable#inject ignores the block if two arguments" # Expected warning to match: /given block not used/ but got: ""
  fails "Enumerable#map yields 2 arguments for a Hash when block arity is 2" # ArgumentError: wrong number of arguments (given 1, expected 2)
  fails "Enumerable#none? when given a pattern argument ignores the block if there is an argument" # Expected warning to match: /given block not used/ but got: ""
  fails "Enumerable#one? when given a pattern argument ignores the block if there is an argument" # Expected warning to match: /given block not used/ but got: ""
  fails "Enumerable#uniq uses eql? semantics" # Expected [1] == [1, 1] to be truthy but was false
  fails "Enumerable#zip raises TypeError when some argument isn't Array and doesn't respond to #to_ary and #to_enum" # NotImplementedError: String#<< not supported. Mutable String methods are currently not supported in Opal.
end
