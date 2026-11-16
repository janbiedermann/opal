# stub
class ::IO
  def nonblock(boolean = true)
    original_mode = @nonblock
    noblock = boolean
    yield self
  ensure
    nonblock = original_mode
  end

  def nonblock=(boolean)
    @nonblock = !!boolean
  end

  def nonblock?
    @nonblock
  end

  # read_nonblock and write_nonblock are the native corelib versions (CRuby
  # defines them natively too); this file only adds the nonblock mode
  # accessors around them.
end
