# NOTE: run npm run format-filters after changing this file
opal_unsupported_filter "UnboundMethod" do
  fails "UnboundMethod#source_range considers eval's start line" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "UnboundMethod#source_range does not cover a heredoc spanning beyond a regular method" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "UnboundMethod#source_range does not cover a heredoc spanning beyond an inline method" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "UnboundMethod#source_range returns nil for core methods" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "UnboundMethod#source_range returns nil if the method is not defined in Ruby" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "UnboundMethod#source_range returns the same range for an unbound method as the method reports" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "UnboundMethod#source_range sets #absolute_path to nil even if an absolute path is given to eval" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "UnboundMethod#source_range sets absolute_path to the real path of the source file" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "UnboundMethod#source_range sets path to the source location path" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "UnboundMethod#source_range sets path when absolute_path is nil" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "UnboundMethod#source_range works for UTF-8 method names and returns byte columns" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "UnboundMethod#source_range works for inline methods" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "UnboundMethod#source_range works for methods defined with define_method" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "UnboundMethod#source_range works for multi-line methods" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "UnboundMethod#source_range works for singleton methods" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "UnboundMethod#syntax_tree currently returns a CallNode for a define_method method" # syntax_tree is a 4.1 port exclusion: Opal defs keep no Prism node for the definition
  fails "UnboundMethod#syntax_tree currently returns a CallNode for a define_method(name, &proc) method" # syntax_tree is a 4.1 port exclusion: Opal defs keep no Prism node for the definition
  fails "UnboundMethod#syntax_tree returns a DefNode for a def method" # syntax_tree is a 4.1 port exclusion: Opal defs keep no Prism node for the definition
end
