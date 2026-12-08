# NOTE: run npm run format-filters after changing this file
opal_filter "Struct" do
  fails_badly "Struct#hash returns different hashes for different struct classes" # A failure in Chromium that once passes, other times it doesn't, most probably related to some kind of undeterminism.
  fails_badly "Struct#hash returns different hashes for structs with different values" # Ditto
end
