require 'uri'

# URI::RFC3986_Parser#make_regexp, the RFC2396-compatibility method the
# gems ask URI::DEFAULT_PARSER for (rack/lint's REQUEST_PATH_ABSOLUTE_FORM
# interpolates it into its own \A...\z literal at load). Upstream's method
# delegates to the RFC2396 parser this one replaced, so both answers come
# from the RFC3986 grammar: with no schemes the absolute-URI pattern, with
# schemes the same pattern restricted to them.

describe 'URI::RFC3986_Parser#make_regexp' do
  it 'answers the absolute-URI pattern with no schemes' do
    pattern = URI::RFC3986_PARSER.make_regexp

    pattern.should =~ 'http://example.com/x?q=1#f'
    pattern.should =~ 'mailto:user@example.com'
    (pattern =~ '/only/a/path').should == nil
    (pattern =~ 'http://ex ample/').should == nil
  end

  it 'stays embeddable in a host literal that adds its own anchors' do
    # the shape rack 3.1+ builds at load: /\A#{URI_PARSER.make_regexp}\z/
    host = /\A#{URI::RFC3986_PARSER.make_regexp}\z/

    host.should =~ 'https://example.com/'
    (host =~ '/origin-form/path').should == nil
  end

  it 'restricts the scheme with one scheme argument' do
    pattern = URI::RFC3986_PARSER.make_regexp('http')

    pattern.should =~ 'http://example.com/a'
    (pattern =~ 'https://example.com/a').should == nil
    (pattern =~ 'ws://example.com/a').should == nil
  end

  it 'restricts the scheme with several scheme arguments' do
    pattern = URI::RFC3986_PARSER.make_regexp(%w[http ws])

    pattern.should =~ 'http://example.com/a'
    pattern.should =~ 'ws://example.com/a'
    (pattern =~ 'https://example.com/a').should == nil
    (pattern =~ 'ftp://example.com/a').should == nil
  end

  it 'takes an array of one like the single argument' do
    pattern = URI::RFC3986_PARSER.make_regexp(['https'])

    pattern.should =~ 'https://example.com/'
    (pattern =~ 'http://example.com/').should == nil
  end
end
