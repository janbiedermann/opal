# backtick_javascript: true
require 'spec_helper'
require 'zlib'

describe 'Zlib on a platform without a zlib module' do
  it 'answers NotImplementedError from every entry, not a raw JavaScript error' do
    # The browsers carry no node:zlib and no Buffer global: the seam guard
    # must fire before any Buffer use, so a Ruby rescue can catch the miss.
    modules = `Opal.platform.modules`
    begin
      `Opal.platform.modules = {}`
      -> { Zlib.crc32('data') }.should raise_error(NotImplementedError)
      -> { Zlib.adler32('data') }.should raise_error(NotImplementedError)
      -> { Zlib.deflate('data') }.should raise_error(NotImplementedError)
      -> { Zlib.inflate('data') }.should raise_error(NotImplementedError)
      -> { Zlib.gzip('data') }.should raise_error(NotImplementedError)
      -> { Zlib.gunzip('data') }.should raise_error(NotImplementedError)
      -> { Zlib::Inflate.new.inflate('data') }.should raise_error(NotImplementedError)
      -> { Zlib::Deflate.new.deflate('data', Zlib::FINISH) }.should raise_error(NotImplementedError)
    ensure
      `Opal.platform.modules = #{modules}`
    end
  end
end
