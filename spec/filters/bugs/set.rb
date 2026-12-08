# NOTE: run npm run format-filters after changing this file
opal_filter "Set" do
  fails "Set#== returns true when the passed Object is a Set and self and the Object contain the same elements" # the should_not == Set[1.0, 2, 3] pair pin: 1.0 IS 1 as one Double primitive, and 1.eql?(1.0) cannot answer both ways
  fails "Set#compare_by_identity compares its members by identity" # String#dup of a primitive answers the same value (frozen-literal model), so b1 and its dup cannot be two identity-distinct members
  fails "Set#compare_by_identity regards #clone'd objects as having different identities" # String#clone of a primitive answers the same value (frozen-literal model)
  fails "Set#compare_by_identity regards #dup'd objects as having different identities" # String#dup of a primitive answers the same value (frozen-literal model)
end
