# NOTE: run npm run format-filters after changing this file
opal_unsupported_filter "Warning" do
  fails "Performance warnings when redefined optimised methods emits performance warning for redefining Integer#+" # CRuby JIT
  fails "Warning.[] raises for non-Symbol category" # Symbol == String
  fails "Warning.[]= emits and suppresses warnings for :deprecated" # CRuby parser deprecation
  fails "Warning.[]= raises for non-Symbol category" # Symbol == String
  fails "Warning.warn returns nil" # popen merges stdout before stderr
end
