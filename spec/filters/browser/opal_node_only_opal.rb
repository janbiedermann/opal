# NOTE: run npm run format-filters after changing this file
opal_filter "spec/opal examples that need the node platform (Process, the filesystem or node zlib)", except: :nodejs do
  fails "Coverage eval mode registers a file-less eval as an uncounted (eval at ...) entry"
  fails "Kernel#eval scope and naming keeps a call on a receiver when the caller has a local of that name"
  fails "YAML reads a file with load_path"
end
