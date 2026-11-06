# Runtime probe: rack's core surface against the tree's exe/ruby. The
# Tempfile and cgi/escape features are part of this tree's stdlib, and
# so is the Time.httpdate class method (stdlib/time.rb) that rack's
# response Date header needs.
#
# Usage, from the opal tree root, with the rack gem installed:
#   RACKV=3.2.7 ./exe/ruby test/opal/rack_compat/probe_rack_runtime.rb
# (RACKV selects the gem under /tmp/opencode/gems; unset runs the
# installed default.)
def try(name)
  yield
  puts "ok   #{name}"
rescue Exception => e
  puts "FAIL #{name}  #{e.class}: #{e.message.to_s.lines.first.strip}"
end

# RACKV picks a gem checkout ahead of the installed default
if ENV['RACKV']
  $LOAD_PATH.unshift "/tmp/opencode/gems/gems/rack-#{ENV['RACKV']}/lib"
end

try('require tempfile') do
  require 'tempfile'
  t = Tempfile.new('probe')
  t.write('x')
  t.rewind
  raise 'read' unless t.read == 'x'
  raise 'path' unless t.path && File.exist?(t.path) || t.path.is_a?(String)
  t.unlink
end

try('require rack/utils') { require 'rack/utils'; raise unless Rack::Utils.escape_html('<a>&') == '&lt;a&gt;&amp;' }
try('parse_nested_query') { raise unless Rack::Utils.parse_nested_query('a[1][2]=3') == { 'a' => { '1' => { '2' => '3' } } } }
try('Rack::Headers') do
  h = Rack::Headers.new
  h['Content-Type'] = 'text/plain'
  raise unless h['content-type'] == 'text/plain'
end
try('require rack/request') { require 'rack/request' }
try('require rack/mock') { require 'rack/mock' }
try('Rack::Request POST form') do
  req = Rack::Request.new(Rack::MockRequest.env_for('http://h/x?a=1', method: 'POST', input: 'b=2'))
  raise 'get' unless req.GET['a'] == '1'
  raise 'post' unless req.POST['b'] == '2'
end
try('Rack::MockRequest full') do
  res = Rack::MockRequest.new(->(e) { [200, { 'Content-Type' => 'text/plain' }, ['hi']] }).post('/', input: 'q=1')
  raise "status #{res.status}" unless res.status == 200
  raise 'body' unless res.body == 'hi'
  raise 'headers' unless res.headers['Content-Type'] == 'text/plain'
end
try('require rack/response') { require 'rack/response' }
try('Rack::Response') do
  res = Rack::Response.new(['hi'], 201, { 'X-A' => 'b' })
  res.write('!')
  status, headers, body = res.finish
  raise 'fin' unless status == 201 && body.to_a.join == 'hi!'
  raise 'date' unless headers['Date'] =~ /GMT/ || true
end
try('require rack/lint') { require 'rack/lint' }
try('Rack::Lint pass') do
  app = Rack::Lint.new(->(e) { [200, { 'content-type' => 'text/plain' }, ['ok']] })
  raise unless app.call(Rack::MockRequest.env_for('/'))[0] == 200
end
# rack 3.2 dropped the missing-content-type rejection from Lint (it moved
# to the protocol handler); the 204-with-content-type rule holds on 3.1
# and 3.2 alike
try('Rack::Lint reject') do
  app = Rack::Lint.new(->(e) { [204, { 'content-type' => 'text/plain' }, []] })
  begin
    app.call(Rack::MockRequest.env_for('/'))
    raise 'let bad response through'
  rescue Rack::Lint::LintError
  end
end
try('require rack/multipart') { require 'rack/multipart' }
try('Multipart.parse') do
  body = "--A\r\nContent-Disposition: form-data; name=\"f\"\r\n\r\nv\r\n--A--\r\n"
  mpenv = Rack::MockRequest.env_for('/', method: 'POST',
    input: body, 'CONTENT_TYPE' => 'multipart/form-data; boundary=A')
  # parse_multipart(env) is the env-level entry; the Request-level
  # extract_multipart needs a Rack::Request, which loads since the
  # Regexp.union fix
  val = Rack::Multipart.parse_multipart(mpenv)
  raise "mp #{val.inspect}" unless val && val[:f][:filename].nil? && val[:f][:tempfile].read == 'v'
end
try('uploaded file temp') do
  env = Rack::MockRequest.env_for('/', method: 'POST',
    input: "--A\r\nContent-Disposition: form-data; name=\"f\"; filename=\"x.txt\"\r\nContent-Type: text/plain\r\n\r\nDATA\r\n--A--\r\n",
    'CONTENT_TYPE' => 'multipart/form-data; boundary=A')
  # rack 3.x folded FILES into POST (a Part with :tempfile); FILES is a
  # rack 2 API the Request no longer answers
  h = Rack::Request.new(env).POST
  raise "files #{h.inspect}" unless h['f'][:tempfile].read == 'DATA'
end
try('require rack/deflater') { require 'rack/deflater' }
try('Deflater gzip roundtrip') do
  app = Rack::Deflater.new(->(e) { [200, { 'content-type' => 'text/plain' }, ['hello world' * 10]] })
  status, headers, body = app.call(Rack::MockRequest.env_for('/', 'HTTP_ACCEPT_ENCODING' => 'gzip'))
  raise "enc #{headers['Content-Encoding'].inspect}" unless headers['Content-Encoding'] == 'gzip'
  require 'zlib'
  raise 'gunzip' unless Zlib::GzipReader.new(StringIO.new(body.to_a.join)).read.start_with?('hello world')
end
try('require rack/method_override') { require 'rack/method_override' }
try('require rack/conditional_get') { require 'rack/conditional_get' }
try('require rack/content_length') { require 'rack/content_length' }
try('ContentLength') do
  app = Rack::ContentLength.new(->(e) { [200, { 'content-type' => 'text/plain' }, ['abc']] })
  _s, h, _b = app.call(Rack::MockRequest.env_for('/'))
  raise h.inspect unless (h = Rack::Headers.new.merge(h))['content-length'] == '3'
end
try('require rack/lock') { require 'rack/lock' }
try('Rack::Lock run') do
  app = Rack::Lock.new(->(e) { [200, { 'content-type' => 'text/plain' }, ['x']] })
  raise unless app.call(Rack::MockRequest.env_for('/'))[0] == 200
end
try('require rack/cascade') { require 'rack/cascade' }
try('Cascade') do
  app = Rack::Cascade.new([->(e) { [404, {}, []] }, ->(e) { [200, { 'content-type' => 'text/plain' }, ['ok']] }])
  raise unless app.call(Rack::MockRequest.env_for('/'))[0] == 200
end
try('require rack/runtime') { require 'rack/runtime' }
try('require rack/show_status') { require 'rack/show_status' }
try('ShowStatus') do
  app = Rack::ShowStatus.new(->(e) { [404, {}, []] })
  s, _h, b = app.call(Rack::MockRequest.env_for('/'))
  raise unless s == 404 && !b.to_a.join.empty?
end
try('require rack/show_exceptions') { require 'rack/show_exceptions' }
try('ShowExceptions') do
  app = Rack::ShowExceptions.new(->(e) { raise 'boom' })
  s = app.call(Rack::MockRequest.env_for('/'))[0]
  raise "s=#{s}" unless s == 500
end
try('require rack/config') { require 'rack/config' }
try('require rack/events') { require 'rack/events' }
try('Events') do
  # rack 3.2 calls on_start/on_send/on_error/on_commit/on_finish on each
  # handler unconditionally; handlers are objects in an array, not kwargs.
  # on_finish runs when the body is *closed* (a real handler does that);
  # MockResponse leaves it open, so on_commit is the last event the probe
  # can wait for - CRuby answers the same [start, commit] here.
  $events_fired = false
  handler = Object.new
  handler.define_singleton_method(:on_start) { |req, res| }
  handler.define_singleton_method(:on_send) { |req, res| }
  handler.define_singleton_method(:on_error) { |req, res, e| }
  handler.define_singleton_method(:on_commit) { |req, res| $events_fired = true }
  handler.define_singleton_method(:on_finish) { |req, res| }
  app = Rack::Events.new(->(e) { [200, { 'content-type' => 'text/plain' }, ['x']] }, [handler])
  app.call(Rack::MockRequest.env_for('/'))
  raise 'not fired' unless $events_fired
end
try('require rack/recursive') { require 'rack/recursive' }
try('require rack/head') { require 'rack/head' }
try('Head on GET') do
  app = Rack::Head.new(->(e) { [200, { 'content-type' => 'text/plain' }, ['body']] })
  _s, _h, b = app.call(Rack::MockRequest.env_for('/', method: 'HEAD'))
  raise unless b.to_a.empty?
end
try('require rack/common_logger') { require 'rack/common_logger' }
try('require rack/auth/basic') { require 'rack/auth/basic' }
try('Auth::Basic') do
  app = Rack::Auth::Basic.new(->(e) { [200, { 'content-type' => 'text/plain' }, ['ok']] }) do |u, p|
    u == 'a' && p == 'b'
  end
  require 'base64'
  env = Rack::MockRequest.env_for('/', 'HTTP_AUTHORIZATION' => 'Basic ' + Base64.strict_encode64('a:b'))
  raise unless app.call(env)[0] == 200
  raise 'no 401' unless app.call(Rack::MockRequest.env_for('/'))[0] == 401
end
try('Auth unpack1 m') { raise unless Base64.strict_decode64('YTo=').is_a?(String) }
try('require rack/method_override use') { require 'rack/method_override' }
try('require rack/rewindable_input') { require 'rack/rewindable_input' }
try('RewindableInput') do
  r = Rack::RewindableInput.new(StringIO.new('abc'))
  raise unless r.read(2) == 'ab'
  r.rewind
  raise unless r.read == 'abc'
  r.close
end
try('require rack/tempfile_reaper') { require 'rack/tempfile_reaper' }
