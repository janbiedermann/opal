# NOTE: run npm run format-filters after changing this file
opal_filter "Kernel" do
  fails "Kernel#Complex when passed a non-Numeric second argument raises TypeError" # Symbol is String: the spec's Symbol argument reaches Complex/Rational as a String, CRuby's TypeError names a Symbol
  fails "Kernel#Complex when passed exception: false and [non-Numeric, Numeric] argument throws a TypeError" # Symbol is String: the spec's Symbol argument reaches Complex/Rational as a String, CRuby's TypeError names a Symbol
  fails "Kernel#Rational raises a TypeError if the first argument is a Symbol" # Symbol is String: the spec's Symbol argument reaches Complex/Rational as a String, CRuby's TypeError names a Symbol
  fails "Kernel#Rational raises a TypeError if the second argument is a Symbol" # Symbol is String: the spec's Symbol argument reaches Complex/Rational as a String, CRuby's TypeError names a Symbol
  fails "Kernel#autoload when called from included module's method setups the autoload on the included module" # order-dependent upstream: when the "autoload relative to the included module works" example runs first the constant is defined and CRuby 4.0.9 fails these same examples under the same shuffle
  fails "Kernel#autoload when called from included module's method the autoload is reachable from the class too" # order-dependent upstream: when the "autoload relative to the included module works" example runs first the constant is defined and CRuby 4.0.9 fails these same examples under the same shuffle
  fails "Kernel#autoload_relative accepts both string and symbol for constant name" # B5 pending: Ruby 4.1 autoload_relative
  fails "Kernel#autoload_relative can autoload in instance_eval with a file context" # B5 pending: Ruby 4.1 autoload_relative
  fails "Kernel#autoload_relative ignores $LOAD_PATH and uses only relative path resolution" # B5 pending: Ruby 4.1 autoload_relative
  fails "Kernel#autoload_relative is a private method" # B5 pending: Ruby 4.1 autoload_relative
  fails "Kernel#autoload_relative loads the file when the constant is accessed" # B5 pending: Ruby 4.1 autoload_relative
  fails "Kernel#autoload_relative raises LoadError if called from eval without file context" # B5 pending: Ruby 4.1 autoload_relative
  fails "Kernel#autoload_relative registers a file to load relative to the current file" # B5 pending: Ruby 4.1 autoload_relative
  fails "Kernel#autoload_relative resolves nested directory paths correctly" # B5 pending: Ruby 4.1 autoload_relative
  fails "Kernel#autoload_relative resolves paths starting with ./" # B5 pending: Ruby 4.1 autoload_relative
  fails "Kernel#autoload_relative returns nil" # B5 pending: Ruby 4.1 autoload_relative
  fails "Kernel#autoload_relative sets the autoload constant in the constant table" # B5 pending: Ruby 4.1 autoload_relative
  fails "Kernel#autoload_relative when Object is frozen raises a FrozenError before defining the constant" # B5 pending: Ruby 4.1 autoload_relative
  fails "Kernel#caller does not include core library methods defined in Ruby" # the frame labels are JS dispatch functions (send2/yieldX) and corelib Ruby frames ride above them; CRuby's caller labels need compiled-function naming Opal does not give them
  fails "Kernel#caller returns an Array of caller locations using a custom offset" # the mspec runner frames Opal counts are JS harness frames, not CRuby's interpreter frames the offset indexes
  fails "Kernel#caller returns an Array with the block given to #at_exit at the base of the stack" # the JS stack carries the Opal queue/runner machinery below the at_exit block, so the stack-base index differs
  fails "Kernel#class returns the class of the object" # Integer/Float are bridged JS numbers: 1.class answers the Number model class, not Integer
  fails "Kernel#eval allows a binding to be captured inside an eval" # a bare-name call whose method exists only at run time is compiled as a plain variable read in the eval'd program (the eval scope_variables bridge), not a send
  fails "Kernel#eval allows creating a new class in a binding" # eval on a Proc#binding is not supported
  fails "Kernel#eval can be aliased" # the aliased eval loses the call-site locals wiring the eval bridge needs
  fails "Kernel#eval does not make Proc locals visible to evaluated code" # the eval bridge shares the closure, so Proc locals stay visible where CRuby hides them
  fails "Kernel#eval does not share locals across eval scopes" # an eval'd local leaks as a closure variable into the next eval of the same binding (the sloppy direct-eval model)
  fails "Kernel#eval parameter forwarding allows ... forwarding" # the ... / * / ** / & forwarding syntax is not parseable inside Kernel#eval's string compile
  fails "Kernel#eval parameter forwarding allows anonymous block parameter forwarding" # the ... / * / ** / & forwarding syntax is not parseable inside Kernel#eval's string compile
  fails "Kernel#eval parameter forwarding allows anonymous keyword parameters forwarding" # the ... / * / ** / & forwarding syntax is not parseable inside Kernel#eval's string compile
  fails "Kernel#eval parameter forwarding allows anonymous rest parameter forwarding" # the ... / * / ** / & forwarding syntax is not parseable inside Kernel#eval's string compile
  fails "Kernel#eval parameter forwarding allows parameter forwarding to super" # the ... / * / ** / & forwarding syntax is not parseable inside Kernel#eval's string compile
  fails "Kernel#eval uses the same scope for local variables when given the same binding" # a bare-name call whose method exists only at run time is compiled as a plain variable read in the eval'd program (the eval scope_variables bridge), not a send
  fails "Kernel#eval with a magic encoding comment allows a magic encoding comment and a subsequent frozen_string_literal magic comment" # magic comments inside an eval'd string are not processed (Opal strings are immutable and encoding-neutral, so the frozen_string_literal/encoding comments have no meaning)
  fails "Kernel#eval with a magic encoding comment ignores the frozen_string_literal magic comment if it appears after a token and warns if $VERBOSE is true" # magic comments inside an eval'd string are not processed (Opal strings are immutable and encoding-neutral, so the frozen_string_literal/encoding comments have no meaning)
  fails "Kernel#eval with a magic encoding comment ignores the magic encoding comment if it is after a frozen_string_literal magic comment" # magic comments inside an eval'd string are not processed (Opal strings are immutable and encoding-neutral, so the frozen_string_literal/encoding comments have no meaning)
  fails "Kernel#eval with refinements activates refinements from the binding" # refinements are not reachable through the eval string compile (using-activation does not travel into $compile'd code)
  fails "Kernel#eval with refinements activates refinements from the eval scope" # refinements are not reachable through the eval string compile (using-activation does not travel into $compile'd code)
  fails "Kernel#exit raises the SystemExit in the main thread if it reaches the top-level handler of another thread" # Thread creation is not available
  fails "Kernel#exit! exits when called from a fiber" # Fiber is not implemented
  fails "Kernel#exit! exits when called from a thread" # Thread creation is not available
  fails "Kernel#freeze causes mutative calls to raise RuntimeError" # String mutation is not supported (the mutating String methods are NotImplementedError stubs)
  fails "Kernel#instance_variable_set on frozen objects raises for frozen objects" # Symbol is String: the :foo receiver is a String primitive, and primitives of that shape silently carry no ivars
  fails "Kernel#is_a? does not take into account `class` method overriding" # defining a singleton method on a String-literal receiver is refused (can't define singleton): Opal String primitives are JS primitives
  fails "Kernel#local_variables contains the locals of the main script" # Symbol is String: local_variables answers Strings where the spec pins the Symbol inspect
  fails "Kernel#object_id returns a different value for two Bignum literals" # ruby/spec's bignum literals past 2**53 round to the same JS double at parse; one primitive, one object_id
  fails "Kernel#open is not redefined by open-uri" # port keeps open-uri's Kernel#open patch by design
  fails "Kernel#printf formatting io is not specified integer formats d works well with large numbers" # the spec's integer literal 1234567890987654321 exceeds 2**53 and rounds to a JS double at parse
  fails "Kernel#printf formatting io is not specified integer formats i works well with large numbers" # the spec's integer literal 1234567890987654321 exceeds 2**53 and rounds to a JS double at parse
  fails "Kernel#printf formatting io is not specified integer formats u works well with large numbers" # the spec's integer literal 1234567890987654321 exceeds 2**53 and rounds to a JS double at parse
  fails "Kernel#printf formatting io is not specified other formats c raises TypeError if converting to String with to_str returns non-String" # BasicObject answers a String-shaped fallback where CRuby raises, and Symbol is String cannot tell the answers apart
  fails "Kernel#printf formatting io is specified integer formats d works well with large numbers" # the spec's integer literal 1234567890987654321 exceeds 2**53 and rounds to a JS double at parse
  fails "Kernel#printf formatting io is specified integer formats i works well with large numbers" # the spec's integer literal 1234567890987654321 exceeds 2**53 and rounds to a JS double at parse
  fails "Kernel#printf formatting io is specified integer formats u works well with large numbers" # the spec's integer literal 1234567890987654321 exceeds 2**53 and rounds to a JS double at parse
  fails "Kernel#printf formatting io is specified other formats c raises TypeError if converting to String with to_str returns non-String" # BasicObject answers a String-shaped fallback where CRuby raises, and Symbol is String cannot tell the answers apart
  fails "Kernel#public_send includes `public_send` in the backtrace when passed a single incorrect argument" # the frame labels are JS dispatch functions (send2/yieldX); CRuby's caller labels need compiled-function naming Opal does not give them
  fails "Kernel#public_send includes `public_send` in the backtrace when passed not enough arguments" # the frame labels are JS dispatch functions (send2/yieldX); CRuby's caller labels need compiled-function naming Opal does not give them
  fails "Kernel#raise re-raises a previously rescued exception with cleaned backtrace and sets a new backtrace" # the frame labels are JS dispatch functions (send2/yieldX); CRuby's caller labels need compiled-function naming Opal does not give them
  fails "Kernel#remove_instance_variable raises for frozen objects" # Symbol is String: the :foo receiver answers the ivar NameError where CRuby sees a frozen Symbol
  fails "Kernel#singleton_class for an IO object with a replaced singleton class looks up singleton methods from the fresh singleton class after an object instance got a new one" # Opal caches the singleton class in $$meta and has no way to replace it behind the object's back as CRuby's C slot allows
  fails "Kernel#singleton_class raises TypeError for Symbol" # Symbol is String: the spec's Symbol receiver is a String and Opal strings can carry a singleton class
  fails "Kernel#singleton_class raises TypeError for a frozen deduplicated String" # an Opal String literal is a JS primitive; its singleton class is materialized on the wrapper instead of CRuby's refusal
  fails "Kernel#sprintf %c raises error when a codepoint isn't representable in an encoding of a format string" # sprintf's %c ignores the format String's encoding (Onigmo codelen/char-range rules are not modeled)
  fails "Kernel#sprintf %c uses the encoding of the format string to interpret codepoints" # sprintf's %c ignores the format String's encoding (Onigmo codelen/char-range rules are not modeled)
  fails "Kernel#sprintf can produce a string with invalid encoding" # an interpolated raw byte is tagged BINARY where CRuby keeps the format's UTF-8 tag over an invalid byte
  fails "Kernel#sprintf integer formats d works well with large numbers" # the spec's integer literal 1234567890987654321 exceeds 2**53 and rounds to a JS double at parse
  fails "Kernel#sprintf integer formats i works well with large numbers" # the spec's integer literal 1234567890987654321 exceeds 2**53 and rounds to a JS double at parse
  fails "Kernel#sprintf integer formats u works well with large numbers" # the spec's integer literal 1234567890987654321 exceeds 2**53 and rounds to a JS double at parse
  fails "Kernel#sprintf other formats c raises TypeError if converting to String with to_str returns non-String" # BasicObject answers a String-shaped fallback where CRuby raises, and Symbol is String cannot tell the answers apart
  fails "Kernel#sprintf raises Encoding::CompatibilityError if both encodings are ASCII compatible and there are not ASCII characters" # sprintf does not run the Encoding::Compatibility check between format and argument (the windows-125x spellings are unregistered conversion names)
  fails "Kernel#system with Fiber scheduler raises TypeError when the scheduler's process_wait does not return a Process::Status" # Fiber scheduler is not implemented
  fails "Kernel#warn :uplevel keyword argument shows the caller of #require and not #require itself with RubyGems loaded" # the required fixture runs through the bundle's eval, so its frame names the bundle, not the .rb file the uplevel cut counts
  fails "Kernel#warn :uplevel keyword argument shows the caller of #require and not #require itself without RubyGems" # the required fixture runs through the bundle's eval, so its frame names the bundle, not the .rb file the uplevel cut counts
  fails "Kernel#warn :uplevel keyword argument skips <internal: core library methods defined in Ruby" # the fixture's $stderr frame filtering runs against JS bundle frames in exe/ruby
  fails "Kernel.autoload after the autoload was satisfied by requiring the file directly defines a regular constant that no longer depends on $LOADED_FEATURES" # the example walks the reload through Thread.new { Marshal.load(...).class }.value; Thread creation is not available
  fails "Kernel.autoload when called from included module's method setups the autoload on the included module" # order-dependent upstream: when the "autoload relative to the included module works" example runs first the constant is defined and CRuby 4.0.9 fails these same examples under the same shuffle
  fails "Kernel.autoload when called from included module's method the autoload is reachable from the class too" # order-dependent upstream: when the "autoload relative to the included module works" example runs first the constant is defined and CRuby 4.0.9 fails these same examples under the same shuffle
  fails "Kernel.autoload_relative is a public method" # B5 pending: Ruby 4.1 autoload_relative
end
