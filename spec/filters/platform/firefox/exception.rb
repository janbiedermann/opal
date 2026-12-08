# NOTE: run npm run format-filters after changing this file
opal_unsupported_filter "Exception" do
  fails "Exception#== returns false if the two exceptions differ only in their backtrace" # ruby_exe is not available in browsers
  fails "Exception#== returns false if the two exceptions differ only in their message" # ruby_exe is not available in browsers
  fails "Exception#== returns false if the two exceptions inherit from Exception but have different classes" # ruby_exe is not available in browsers
  fails "Exception#== returns true if both exceptions have the same class, the same message, and the same backtrace" # ruby_exe is not available in browsers
  fails "Exception#backtrace contains lines of the same format for each prior position in the stack" # Expected "http://localhost:9385/index.js:373524:10:in `'" =~ /^.+:\d+:in `[^`]+'$/ to be truthy but was nil
  fails "Interrupt.new returns an instance of interrupt with no message given" # NoMethodError: undefined method `[]' for nil
  fails "Interrupt.new takes an optional message argument" # NoMethodError: undefined method `[]' for nil
  fails "Invoking a method when the method is not available should omit the method_missing call from the backtrace for NameError" # Expected "http://localhost:9385/index.js:2057:37:in `method_missing_stub'" not to include "method_missing"
  fails "Invoking a method when the method is not available should omit the method_missing call from the backtrace for NoMethodError" # Expected "http://localhost:9385/index.js:2057:37:in `method_missing_stub'" not to include "method_missing"
  fails "SignalException can be rescued" # NotImplementedError: NotImplementedError
  fails "SignalException#signm returns the signal name" # Expected SignalException but got: NotImplementedError (NotImplementedError)
  fails "SignalException#signo returns the signal number" # Expected SignalException but got: NotImplementedError (NotImplementedError)
  fails "SignalException.new raises an exception with an invalid first argument type" # Expected ArgumentError but got: NoMethodError
  fails "SignalException.new raises an exception with an invalid signal name" # Expected ArgumentError but got: NoMethodError (undefined method `[]' for nil)
  fails "SignalException.new raises an exception with an invalid signal number" # Expected ArgumentError but got: NoMethodError (undefined method `key' for nil)
  fails "SignalException.new takes a signal name with SIG prefix as the first argument" # NoMethodError: undefined method `[]' for nil
  fails "SignalException.new takes a signal name without SIG prefix as the first argument" # NoMethodError: undefined method `[]' for nil
  fails "SignalException.new takes a signal number as the first argument" # NoMethodError: undefined method `[]' for nil
  fails "SignalException.new takes a signal symbol with SIG prefix as the first argument" # NoMethodError: undefined method `[]' for nil
  fails "SignalException.new takes a signal symbol without SIG prefix as the first argument" # NoMethodError: undefined method `[]' for nil
  fails "SignalException.new takes an optional message argument with a signal number" # NoMethodError: undefined method `[]' for nil
  fails "SystemExit sets the exit status and exits silently when raised when subclassed" # NotImplementedError: NotImplementedError
  fails "SystemExit sets the exit status and exits silently when raised" # NotImplementedError: NotImplementedError
  fails "The rescue keyword without rescue expression will not rescue exceptions except StandardError" # NoMethodError: undefined method `[]' for nil
end
