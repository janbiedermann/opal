# NOTE: run npm run format-filters after changing this file
opal_filter "Set" do
  fails "Set#== returns true when the passed Object is a Set and self and the Object contain the same elements" # Expected Set[1, 2, 3] == Set[1, 2, 3] to be falsy but was true
  fails "Set#compare_by_identity compares its members by identity" # Expected ["a", "b"] == ["a", "b", "b"] to be truthy but was false
  fails "Set#compare_by_identity is not equal to set what does not compare by identity" # Expected Set[1, 2] == Set[1, 2] to be falsy but was true
  fails "Set#compare_by_identity regards #clone'd objects as having different identities" # Expected ["a"] == ["a", "a"] to be truthy but was false
  fails "Set#compare_by_identity regards #dup'd objects as having different identities" # Expected ["a"] == ["a", "a"] to be truthy but was false
end
