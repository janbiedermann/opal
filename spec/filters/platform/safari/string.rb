# NOTE: run npm run format-filters after changing this file
opal_filter "String" do
  fails "String#+@ if file has \"frozen_string_literal: true\" magic comment returns mutable copy of a literal" # mspec's ruby_exe helper calls File.exist?, not available in the browser runner
end
