require 'spec_helper'
require 'date'

# Extra shapes the ext/date-shaped strptime/parse port implements beyond
# what the library/{date,datetime} suites pin: the completion table's
# week-number forms, the %y compaction, the rfc2822 fallback in
# DateTime.parse, and the fractional-jd Date model. Ground truth probed
# against CRuby 4.0.9.
describe "Date strptime completion" do
  it "completes year and week-number %U from Sunday's week" do
    Date.strptime('2010/1', '%Y/%U').should == Date.new(2010, 1, 3)
  end

  it "completes year and week-number %W from Monday's week" do
    Date.strptime('2010/1', '%Y/%W').should == Date.new(2010, 1, 4)
  end

  it "completes the commercial date from %G and %u" do
    Date.strptime('2008 1', '%G %u').should == Date.new(2007, 12, 31)
  end

  it "combines %Y with a week day" do
    Date.strptime('2007 4', '%Y %w').should == Date.new(2007, 1, 4)
  end

  it "compacts a two digit %y around 1969/2000" do
    Date.strptime('04/06/69', '%m/%d/%y').should == Date.new(1969, 4, 6)
    Date.strptime('04/06/68', '%m/%d/%y').should == Date.new(2068, 4, 6)
  end

  it "parses the names of the full %c notation" do
    Date.strptime('Thu Apr  6 00:00:00 2000', '%a %b %e %H:%M:%S %Y').should == Date.new(2000, 4, 6)
    Date.strptime('Thursday, April, 6 2000', '%A, %B, %e %Y').should == Date.new(2000, 4, 6)
  end

  it "answers the fragments hash and nil for a mismatch" do
    Date._strptime('2000-04-06', '%F').should == { year: 2000, mon: 4, mday: 6 }
    Date._strptime('nope', '%F').nil?.should == true
  end
end

describe "Date with a fractional Julian day" do
  it "answers the day number from #jd and keeps the fraction in #ajd" do
    d = Date.jd(2451545.5)
    d.jd.should == 2451545
    d.ajd.should == 2451545
    (d - Date.new(2000, 1, 1)).should == Rational(1, 2)
  end

  it "compares through the day fraction" do
    d = Date.jd(2451545.5)
    (d == Date.new(2000, 1, 1)).should == false
    (d > Date.new(2000, 1, 1)).should == true
  end
end

describe "DateTime parse extras" do
  it "parses the rfc2822 notation with its zone word" do
    DateTime.parse('Thu, 08 Nov 2012 15:43:59 GMT').to_s.should == '2012-11-08T15:43:59+00:00'
    DateTime.parse('Thu, 08 Nov 2012 15:43:59 EST').offset.should == Rational(-5, 24)
  end

  it "parses a compact date with a separate clock" do
    DateTime.parse('2007.10.01 15:30:00').to_s.should == '2007-10-01T15:30:00+00:00'
  end

  it "reads the rfc2822 zone offset in the fragments" do
    Date._rfc2822('Thu, 08 Nov 2012 15:43:59 EST')[:offset].should == -18000
    Date._rfc2822('Thu, 08 Nov 2012 15:43:59 -0800')[:offset].should == -28800
  end

  it "raises Date::Error (an ArgumentError) for an unparseable string" do
    -> { DateTime.parse('fribble') }.should.raise(Date::Error)
    (Date::Error < ::ArgumentError).should == true
  end
end
