# NOTE: run npm run format-filters after changing this file
opal_filter "Date" do
  fails "Date constants freezes MONTHNAMES, DAYNAMES, ABBR_MONTHNAMES, ABBR_DAYSNAMES" # no mutable String#<<: the probe dies in NotImplementedError, never reaching the FrozenError check
  fails "Date#deconstruct_keys ignores non-Symbol keys" # Symbol == String: a String key is indistinguishable from a Symbol and matches
  fails "Date#deconstruct_keys it raises error when argument is neither nil nor array" # Symbol == String: a Symbol argument answers class String, and mspec formats the mismatch through String#<< (unsupported)
end
