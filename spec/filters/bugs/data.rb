# NOTE: run npm run format-filters after changing this file
opal_filter "Data" do
  fails "Data#initialize raises ArgumentError if unknown keyword is given which is convertable to String" # Expected "unknown keyword: :system".include? "unknown keyword: \"system\"" to be truthy but was false
end
