# NOTE: run npm run format-filters after changing this file
opal_filter "DateTime" do
  fails "DateTime#deconstruct_keys ignores non-Symbol keys" # Symbol == String: a String key is indistinguishable from a Symbol and matches
  fails "DateTime#deconstruct_keys it raises error when argument is neither nil nor array" # Symbol == String: a Symbol argument answers class String, and mspec formats the mismatch through String#<< (unsupported)
end
