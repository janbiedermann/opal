# NOTE: run npm run format-filters after changing this file
opal_filter "Etc" do
  fails "Etc.getgrgid can be called safely by multiple threads" # No Thread.new: stdlib/thread.rb answers NotImplementedError, so the 20-thread walk cannot run
end
