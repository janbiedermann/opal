# NOTE: run npm run format-filters after changing this file
opal_filter "English" do
  fails "English aliases $! to $ERROR_INFO and $ERROR_INFO still returns an Exception with a backtrace" # Integer#/ stays raw JS division (the floor-#/-0 pair pins), so 1/0 answers Infinity instead of raising and $ERROR_INFO is never set
  fails "English aliases $@ to $ERROR_POSITION and $ERROR_POSITION still returns a backtrace" # Integer#/ stays raw JS division (the floor-#/-0 pair pins), so 1/0 answers Infinity instead of raising and $ERROR_POSITION is never set
end
