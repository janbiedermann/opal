require_relative '../../../spec_helper'

describe "Random formatter helpers" do
  it "answers US-ASCII base64 strings" do
    str = Random.base64(60)
    str.length.should == 80
    str.should.match(/\A[A-Za-z0-9+\/]{80}\z/)
    str.encoding.should == Encoding::US_ASCII
  end

  it "answers unpadded urlsafe base64 by default" do
    str = Random.urlsafe_base64(9)
    str.length.should == 12
    str.should.match(/\A[A-Za-z0-9_-]+\z/)
    str.encoding.should == Encoding::US_ASCII
  end

  it "takes padding as a keyword and pads when it is true" do
    Random.urlsafe_base64(1, padding: true).should.match(/\A[A-Za-z0-9_-]{2}==\z/)
    Random.urlsafe_base64(1).should.match(/\A[A-Za-z0-9_-]{2}\z/)
  end
end
