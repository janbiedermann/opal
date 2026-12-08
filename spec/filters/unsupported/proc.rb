# NOTE: run npm run format-filters after changing this file
opal_unsupported_filter "Proc" do
  fails "Proc#source_range considers eval's start line" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range returns nil for a core method that has been proc-ified" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range returns the same range for a proc-ified method as the method reports" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range sets #absolute_path to nil even if an absolute path is given to eval" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range sets #path when #absolute_path is nil" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range sets absolute_path to the real path of the source file" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range sets path to the source location path" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range uses the '}' as the end bound for a Proc with a heredoc inside" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range works for -> {}" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range works for Proc.new {}" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range works for blocks passed to calls with receivers" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range works for define_method & to_proc" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range works for for-loop body procs" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range works for lambda {}" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range works for multi-line procs" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range works for proc {}" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range works for returned blocks" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#source_range works with multibyte characters and return byte columns" # source_range is a 4.1 port exclusion: Opal defs carry no parse-tree source range
  fails "Proc#syntax_tree currently returns a CallNode and not a BlockNode for a block with rescue" # syntax_tree is a 4.1 port exclusion: Opal defs keep no Prism node for the definition
  fails "Proc#syntax_tree currently returns a CallNode and not a BlockNode for a block" # syntax_tree is a 4.1 port exclusion: Opal defs keep no Prism node for the definition
  fails "Proc#syntax_tree does not return implicit parameter nodes" # syntax_tree is a 4.1 port exclusion: Opal defs keep no Prism node for the definition
  fails "Proc#syntax_tree returns a ForNode for a for-loop block" # syntax_tree is a 4.1 port exclusion: Opal defs keep no Prism node for the definition
  fails "Proc#syntax_tree returns a LambdaNode for a stabby lambda" # syntax_tree is a 4.1 port exclusion: Opal defs keep no Prism node for the definition
end
