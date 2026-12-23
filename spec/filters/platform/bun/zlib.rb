# NOTE: run npm run format-filters after changing this file
opal_filter "Zlib" do
  fails "Zlib.deflate deflates some data" # Bun's zlib build emits slightly different deflate bytes than the golden stream the spec pins
end
