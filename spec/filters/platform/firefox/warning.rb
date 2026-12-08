# NOTE: run npm run format-filters after changing this file
opal_filter "Warning" do
  fails "Warning.[]= emits and suppresses warnings for :deprecated" # ruby_exe is not available in browsers
  fails "Warning.warn returns nil" # ruby_exe is not available in browsers
end
