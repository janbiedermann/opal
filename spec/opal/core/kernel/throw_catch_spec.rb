describe 'Kernel#throw while a matching catch is active' do
  it 'is invisible to every rescue clause and reaches the catch' do
    seen = []
    result = catch(:jump) do
      begin
        throw(:jump, 42)
      rescue => e
        seen << [:standard_error, e.class]
      rescue Exception => e
        seen << [:exception, e.class]
      end
      :not_reached
    end

    result.should == 42
    seen.should == []
  end

  it 'answers the throw value and leaves $! cleared' do
    log = []
    catch(:jump) do
      begin
        throw(:jump)
      ensure
        log << :ensure
      end
      :not_reached
    end.should == nil

    log.should == [:ensure]
    $!.should == nil
  end

  it 'stays an ordinary UncaughtThrowError when no catch matches the tag' do
    caught = nil
    value = catch(:other) do
      begin
        throw(:jump, 7)
      rescue UncaughtThrowError => e
        caught = e
        :rescued
      end
    end

    value.should == :rescued
    caught.tag.should == :jump
    caught.value.should == 7
  end

  it 'is not taken by catch when the error is raised instead of thrown' do
    -> { catch(:same) { raise UncaughtThrowError.new(:same, 1) } }.
      should raise_error(UncaughtThrowError)
  end
end
