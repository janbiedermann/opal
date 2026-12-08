# NOTE: run npm run format-filters after changing this file
opal_unsupported_filter "Warning" do
  fails "Performance warnings when redefined optimised methods emits performance warning for redefining Integer#+" # CRuby emits this from its JIT optimizer; Opal has no optimization layer to warn about
  fails "Warning.[] raises for non-Symbol category" # Symbol is String: the spec String category is the same value as the legal :noop Symbol, only the non-String arms can raise TypeError here
  fails "Warning.[]= raises for non-Symbol category" # Symbol is String: the spec String category is the same value as the legal :noop Symbol, only the non-String arms can raise TypeError here
end
