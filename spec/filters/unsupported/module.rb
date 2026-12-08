# NOTE: run npm run format-filters after changing this file
opal_unsupported_filter "Module#name constant-path resolution" do
  fails "Module#name changes for a nested module when the module is reachable through a constant path" # memoized naming: no constant-path search
  fails "Module#name changes when a class is reachable through a constant path" # memoized naming: no constant-path search
  fails "Module#name changes when a module in a cycle of anonymous modules is reachable through a constant path" # memoized naming; the cycle walk is guarded and answers nil
  fails "Module#name changes when a module nested in a cycle of anonymous modules is reachable through a constant path" # memoized naming; the cycle walk is guarded and answers nil
  fails "Module#name changes when the module is reachable through a constant path set with const_set" # memoized naming: no constant-path search
  fails "Module#name is set in #const_added callback for a nested module when an outer module defined in the top-level scope" # needs the fixtures/name load of another example to have run first (example order is randomized) plus constant-path naming
end

opal_unsupported_filter "Module#define_method" do
  fails "Module#define_method raises TypeError when #to_str called on non-String name returns non-String value" # String#<< unsupported (spec harness)
  fails "Module#define_method when passed a Proc object and a method is defined inside defines the nested method in the default definee where the Proc was created" # definee of a def inside a called lambda
end
