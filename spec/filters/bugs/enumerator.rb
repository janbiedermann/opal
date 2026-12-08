# NOTE: run npm run format-filters after changing this file
opal_filter "Enumerator" do
  fails "Enumerator#feed can be called for each iteration" # NotImplementedError: Opal doesn't support Enumerator#feed
  fails "Enumerator#feed causes yield to return the value if called during iteration" # NotImplementedError: Opal doesn't support Enumerator#feed
  fails "Enumerator#feed raises a TypeError if called more than once without advancing the enumerator" # NotImplementedError: Opal doesn't support Enumerator#feed
  fails "Enumerator#feed returns nil" # NotImplementedError: Opal doesn't support Enumerator#feed
  fails "Enumerator#feed sets the future return value of yield if called before advancing the iterator" # NotImplementedError: Opal doesn't support Enumerator#feed
  fails "Enumerator#feed sets the return value of Yielder#yield" # NotImplementedError: Opal doesn't support Enumerator#feed
  fails "Enumerator::ArithmeticSequence.allocate is not defined" # Opal classes always allocate; 'allocator undefined for Enumerator::ArithmeticSequence' is unraisable
  fails "Enumerator::ArithmeticSequence.new is not defined" # Class#new is always defined; the NoMethodError is unraisable
end
