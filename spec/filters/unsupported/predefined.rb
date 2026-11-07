# NOTE: run npm run format-filters after changing this file
opal_unsupported_filter "predefined globals" do
  fails "Global variable $0 actually sets the program name" # node process.argv0
  fails "Predefined global $! is Fiber-local" # no Fiber
  fails "Predefined global $& is read-only when aliased" # String#<< unsupported (spec harness)
  fails "Predefined global $' is read-only when aliased" # String#<< unsupported (spec harness)
  fails "Predefined global $+ is read-only when aliased" # String#<< unsupported (spec harness)
  fails "Predefined global $-0 makes a new frozen String from the assigned String" # no $/ setter hook
  fails "Predefined global $-0 makes a new frozen String if it's not frozen" # no $/ setter hook
  fails "Predefined global $-0 warns if assigned non-nil" # no $/ setter hook
  fails "Predefined global $/ makes a new frozen String from the assigned String" # no $/ setter hook
  fails "Predefined global $/ makes a new frozen String if it's not frozen" # no $/ setter hook
  fails "Predefined global $/ warns if assigned non-nil" # no $/ setter hook
  fails "Predefined global $@ allows the user to set backtrace locations from a rescued exception" # no backtrace_locations model
  fails "Predefined global $@ is Fiber-local" # no Fiber
  fails "Predefined global $@ raises a TypeError when passed a Symbol" # Symbol == String
  fails "Predefined global $@ raises a TypeError when the Array contains a Symbol" # Symbol == String
  fails "Predefined global $\\ warns if assigned non-nil" # no $/ setter hook
  fails "Predefined global $` is read-only when aliased" # String#<< unsupported (spec harness)
end
