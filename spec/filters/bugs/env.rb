# NOTE: run npm run format-filters after changing this file
opal_filter "ENV" do
  fails "ENV.[] uses the locale encoding if Encoding.default_internal is nil" # Expected #<Encoding:UTF-8> == #<Encoding:ASCII-8BIT> to be truthy but was false
  fails "ENV.[]= supports concurrent access from multiple threads" # NotImplementedError: Thread creation is not available on this runtime
  fails "ENV.replace matches a variable name by its bytes regardless of the key's encoding" # retag model gap: #b and #encode only retag an Opal String, so key spellings in other encodings compare equal and the byte-level ENV key split CRuby makes cannot exist
  fails "ENV.shift uses the locale encoding if Encoding.default_internal is nil" # Expected #<Encoding:UTF-8> to be identical to #<Encoding:ASCII-8BIT>
end
