# NOTE: run npm run format-filters after changing this file
opal_filter "Tempfile" do
  fails "Tempfile#_close is protected" # Opal does not model protected visibility
  fails "Tempfile.create when called with a second positional argument raises TypeError if argument can not be converted to a String" # Symbol is String: no conversion error to raise
  fails "Tempfile.create when called with a single positional argument raises ArgumentError if passed something else than a String or an array of Strings" # Symbol is String: no conversion error to raise
  fails "Tempfile.create when called with other options passes them along to File.open" # ArgumentError: unknown encoding name - IBM037
  fails "Tempfile.open passes the third argument (options) to open" # ArgumentError: unknown encoding name - IBM037
end
