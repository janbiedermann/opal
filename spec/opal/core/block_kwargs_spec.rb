describe 'Keyword-form arguments yielded to blocks keep their form' do
  it 'delivers yield kwargs to the block kwargs slot but never a positional Hash' do
    def opal_bkw_kw; yield k: 1; end
    result = nil
    opal_bkw_kw { |**kw| result = kw }
    result.should == {k: 1}

    def opal_bkw_h(h); yield h; end
    opal_bkw_h({ 'k' => 1 }) { |**kw| result = kw }
    result.should == {}
    opal_bkw_h({ 'k' => 1 }) { |a, **kw| result = [a, kw] }
    result.should == [{'k' => 1}, {}]
  end

  it 'does not expand a yielded Array across a block with keyword parameters' do
    def opal_bkw_y(x); yield x; end
    opal_bkw_y([1, 2]) { |a, b: :b, c: :c| [a, b, c].should == [[1, 2], :b, :c] }
    opal_bkw_y([1, 2]) { |a, **k| [a, k].should == [[1, 2], {}] }
  end

  it 'ignores a positional tail that lands in the kwargs slot' do
    def opal_bkw_y2(x, y); yield x, y; end
    opal_bkw_y2(1, 2) { |a, **k| [a, k].should == [1, {}] }
    opal_bkw_y2(1, 2) { |a, b: 9| [a, b].should == [1, 9] }
  end

  it 'names every missing required keyword in one ArgumentError' do
    def opal_bkw_y3(x); yield x; end
    -> { opal_bkw_y3([1, 2]) { |a, b:, c:| [a, b, c] } }
      .should raise_error(ArgumentError, 'missing keywords: :b, :c')

    def opal_bkw_needs_one(a:, b: 2); [a, b]; end
    -> { opal_bkw_needs_one(b: 3) }.should raise_error(ArgumentError, 'missing keyword: :a')
  end

  it 'rejects an extra positional argument for a lambda with keyword parameters' do
    l = lambda { |**| }
    l.call.should == nil
    l.call(a: 1, b: 2).should == nil
    -> { l.call(1) }.should raise_error(ArgumentError)
  end
end
