# NOTE: run npm run format-filters after changing this file
opal_unsupported_filter "MatchData" do
  fails "MatchData#[Symbol] returns matches in the String's encoding" # Expected #<Encoding:UTF-8> == #<Encoding:EUC-JP> to be truthy but was false
  fails "MatchData#deconstruct_keys does not accept non-Symbol keys" # NotImplementedError: String#<< not supported. Mutable String methods are currently not supported in Opal.
  fails "MatchData#deconstruct_keys it raises error when argument is neither nil nor array" # NotImplementedError: String#<< not supported. Mutable String methods are currently not supported in Opal.
  fails "MatchData#string returns a frozen copy of the matched string for gsub!(String)" # NotImplementedError: String#gsub! not supported. Mutable String methods are currently not supported in Opal.
  fails "MatchData.allocate is undefined" # Expected NoMethodError but no exception was raised (#<MatchData>(#pretty_inspect raised #<NoMethodError: undefined method `named_captures' for nil>) was returned)
end
