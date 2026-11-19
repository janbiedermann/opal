# NOTE: run npm run format-filters after changing this file
opal_filter "Matrix" do
  fails "Matrix#/ returns the result of dividing self by a Bignum" # Opal Integer#/ answers Float (JS division); the floor-Integer family stays filtered in corelib numeric specs too
  fails "Matrix#/ returns the result of dividing self by a Fixnum" # same corelib gap: 1 / 2 answers 0.5, so elementwise e / other cannot answer CRuby's floor 0
  fails "Matrix#each with an argument raises an ArgumentError for unrecognized argument" # Symbol is String: the "all" spelling matches the :all branch, and every String is_a?(Symbol)
  fails "Matrix#each_with_index with an argument raises an ArgumentError for unrecognized argument" # same Symbol-is-String gap: each_with_index("all") reaches the :all branch
  fails "Matrix#eql? returns false if some elements are == but not eql?" # Opal answers 1.eql?(1.0) true (JS numbers share Hash-key identity), so the deep Array#eql? walk cannot answer false here
  fails "Matrix#find_index with two arguments raises an ArgumentError for an unrecognized last argument" # same Symbol-is-String gap: find_index(1, "all") reaches the :all branch
  fails "Matrix.new is private" # no method-visibility model yet (the privacy family, ~50 names); Module#private_methods(false) answers []
  fails "Vector#eql? returns false when there are a pair corresponding elements which are not equal in the sense of Kernel#eql?" # same JS-number identity gap as Matrix#eql? above: Vector[5].eql?(Vector[5.0]) walks Array#eql?, and 5.eql?(5.0) is one and the same number
end
