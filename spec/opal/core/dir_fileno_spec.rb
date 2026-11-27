require 'spec_helper'

# (the Dir fd is emulated on node - opendir has no descriptor - but its number
# still has to come out of the process's real fd table, so a Dir and a File or
# $stdout can never share one)
if Opal.JS[:platform].JS[:dir_open]
  describe 'Dir file descriptors' do
    it 'numbers a Dir outside the stdio range' do
      Dir.open(Dir.pwd) do |dir|
        dir.fileno.should.is_a?(Integer)
        dir.fileno.should > $stderr.fileno
      end
    end

    it 'refuses a file descriptor that is not a directory' do
      # (ruby/spec passes $stdout.fileno to Dir.fchdir; a Dir holding that
      # number in an emulation table would answer 0 instead)
      -> { Dir.fchdir($stdout.fileno) }.should raise_error(SystemCallError)
      -> { Dir.fchdir($stdout.fileno) { } }.should raise_error(SystemCallError)
    end

    it 'keeps the file descriptor in Dir.for_fd' do
      Dir.open(Dir.pwd) do |dir|
        twin = Dir.for_fd(dir.fileno)
        twin.fileno.should == dir.fileno
        # (CRuby's for_fd dirs carry no path: the fd is the whole identity)
        twin.path.should == nil
      end
    end

    it 'closes the shared DIR* only once' do
      dir = Dir.open(Dir.pwd)
      twin = Dir.for_fd(dir.fileno)
      dir.close
      -> { twin.close }.should raise_error(Errno::EBADF)
    end
  end
end
