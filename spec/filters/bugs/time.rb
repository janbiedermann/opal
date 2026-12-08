# NOTE: run npm run format-filters after changing this file
opal_filter "Time" do
  fails "Time#_dump is a private method" # Opal tracks no method visibility (corelib/unsupported answers every name public)
  fails "Time#deconstruct_keys ignores non-Symbol keys" # Symbol == String, so a Hash with String keys is indistinguishable and nothing is filtered out
  fails "Time#deconstruct_keys it raises error when argument is neither nil nor array" # the TypeError message names String where CRuby names Symbol (Symbol == String)
  fails "Time#getlocal with a timezone argument subject's class implements .find_timezone method does not call .find_timezone if passed any not string/numeric/timezone timezone argument" # the TypeError names a Symbol argument as String (Symbol == String)
  fails "Time#strftime with %z formats a local time with positive UTC offset as '+HHMM'" # %z reads the host zone live and the spec restores TZ before the assertion; CRuby captures the offset at creation
  fails "Time._load is a private method" # Opal tracks no method visibility (corelib/unsupported answers every name public)
  fails "Time.at passed Numeric passed Rational returns Time with correct nanoseconds" # the Rational numerator is 1.49e18, past 2**53 - the literal loses precision at parse
  fails "Time.local uses the 'CET' timezone with TZ=Europe/Amsterdam in 1970" # node ICU answers Central European Standard Time, not the CET abbreviation
  fails "Time.new has at least microsecond precision" # the JavaScript Date clock answers milliseconds (nsec is always a multiple of 1e6)
  fails "Time.new uses the 'CET' timezone with TZ=Europe/Amsterdam in 1970" # node ICU answers Central European Standard Time, not the CET abbreviation
  fails "Time.new with a timezone argument subject's class implements .find_timezone method does not call .find_timezone if passed any not string/numeric/timezone timezone argument" # the TypeError names a Symbol argument as String (Symbol == String)
  fails "Time.now has at least microsecond precision" # the JavaScript Date clock answers milliseconds (nsec is always a multiple of 1e6)
end
