# NOTE: run npm run format-filters after changing this file
opal_filter "CGI" do
  fails "CGI.escapeURIComponent produces a copy of an empty string" # Opal strings compare by value, copies are indistinguishable
  fails "CGI.unescapeURIComponent decodes an empty string as an empty string with target encoding" # Opal strings compare by value, copies are indistinguishable
  fails "CGI.unescapeURIComponent leaves any non-percent-encoded characters as-is" # Opal strings compare by value, copies are indistinguishable
  fails "CGI.unescapeURIComponent leaves sequences which can't be a percent-encoded octet as-is" # Opal strings compare by value, copies are indistinguishable
  fails "CGI.unescapeURIComponent when source string specifies octets invalid in target encoding uses source string's encoding even if it's also invalid" # Opal cannot hold raw invalid octets in a legacy-encoded String
  fails "CGI.unescapeURIComponent when source string specifies octets invalid in target encoding uses source string's encoding" # Opal cannot hold raw invalid octets in a legacy-encoded String
end
