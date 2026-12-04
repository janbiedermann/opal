# NOTE: run npm run format-filters after changing this file
opal_filter "Dir" do
  fails "Dir#chdir does not raise an Errno::ENOENT if the original directory no longer exists" # node chdir is path-based: it cannot fchdir back through an unlinked directory
  fails "Dir#scan returns an Array of filenames in an existing directory including dotfiles" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir#scan returns children names encoded with the filesystem encoding by default" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir#scan returns children names transcoded to the default internal encoding" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir#scan yields filename and type in an existing directory including dotfiles" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.[] does not recurse through a symlink to an ancestor directory" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.[] follows multiple directory symlinks along a path with '***/'" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.[] matches a cyclic directory symlink itself without descending into it" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.[] raises an Encoding::CompatibilityError if the argument encoding is not compatible with US-ASCII" # Expected CompatibilityError but no exception was raised ([] was returned)
  fails "Dir.[] searches separate symlinks to the same directory independently" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.[] treats consecutive recursive components containing '***' as '***'" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.[] with base: follows directory symlinks relative to a Dir opened with a relative path" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.[] with base: follows directory symlinks relative to a Dir opened with an absolute path" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.[] with base: follows directory symlinks relative to a relative path and stops at cycles" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.[] with base: follows directory symlinks relative to an absolute path and stops at cycles" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.[] with base: uses the current directory when base is '.', '', or nil" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.exist? doesn't require the name to have a trailing slash" # NotImplementedError: String#sub! not supported. Mutable String methods are currently not supported in Opal.
  fails "Dir.glob does not recurse through a symlink to an ancestor directory" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.glob follows multiple directory symlinks along a path with '***/'" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.glob matches a cyclic directory symlink itself without descending into it" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.glob raises an Encoding::CompatibilityError if the argument encoding is not compatible with US-ASCII" # Expected CompatibilityError but no exception was raised ([] was returned)
  fails "Dir.glob searches separate symlinks to the same directory independently" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.glob treats consecutive recursive components containing '***' as '***'" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.glob with base: follows directory symlinks relative to a Dir opened with a relative path" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.glob with base: follows directory symlinks relative to a Dir opened with an absolute path" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.glob with base: follows directory symlinks relative to a relative path and stops at cycles" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.glob with base: follows directory symlinks relative to an absolute path and stops at cycles" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.glob with base: uses the current directory when base is '.', '', or nil" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.mktmpdir when passed [Object] raises an ArgumentError" # Expected ArgumentError but no exception was raised ("/tmp/symbol20250420--b1gof" was returned)
  fails "Dir.mktmpdir when passed a block removes the tmp-dir after executing the block" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.scan accepts an options Hash" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.scan calls #to_path on non-String arguments" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.scan handles FIFO" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.scan handles character devices" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.scan handles socket" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.scan handles symlink" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.scan raises a SystemCallError if called with a nonexistent directory" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.scan returns an Array of filename and type pairs in an existing directory including dotfiles" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.scan returns children names encoded with the filesystem encoding by default" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.scan returns children names encoded with the specified encoding" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.scan returns children names transcoded to the default internal encoding" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
  fails "Dir.scan yields filename and type in an existing directory including dotfiles" # B6 pending: Ruby 4.1 Dir.glob '***' symlink walk and Dir#scan
end
