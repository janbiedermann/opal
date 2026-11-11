require 'spec_helper'
require 'date'

# The ruby/spec family covers the filter machinery; this pins CRuby's exact
# key sets and the zone spelling (DateTime#zone is the offset, never a name)
describe 'Date and DateTime deconstruction' do
  it 'answers exactly the Date keys' do
    d = Date.new(2022, 10, 5)
    d.deconstruct_keys(nil).should == { year: 2022, month: 10, day: 5, yday: 278, wday: 3 }
    d.deconstruct_keys([:start, :mday, :sg]).should == {}
  end

  it 'answers the DateTime keys with the offset spelled +HH:MM' do
    dt = DateTime.new(2022, 10, 5, 13, 30, 15, '+05:30')
    dt.deconstruct_keys(nil).should == {
      year: 2022, month: 10, day: 5, yday: 278, wday: 3,
      hour: 13, min: 30, sec: 15, sec_fraction: (0/1), zone: '+05:30',
    }
    DateTime.new(-4712, 1, 1, 0, 0, 0, '-03:00').zone.should == '-03:00'
    DateTime.new(2022, 10, 5).zone.should == '+00:00'
  end
end
