# The smallest app worth serving: a hello line, a POST /echo, and a
# WebSocket echo through the rack.upgrade API (the iodine-style
# upgrade convention: on an upgrade request the app puts its handler
# into env['rack.upgrade'] and answers [0, {}, []]). The Opal::Assets
# middleware in front of it compiles and serves the browser side
# (/app.js -> app.rb, no build step).
#
# Run it from this directory with the built command (rack is not
# vendored; the Gemfile here carries it, and the checkout's bundler
# installs it where the command's RubyGems will activate it):
#
#   npm run build                # in the repository root
#   ../../exe/bundler install    # in this directory
#   ../../exe/up -p 9292
#
# exe/up.exe, the single-file build, works the same and carries the
# whole toolchain inside it. README.md next to this file shows the
# probes.

use Opal::Assets

class EchoSocket
  # The upgrade handler receives on_open/on_message/on_drained/on_close
  # with a PubSubClient (subscribe/publish work across connections).
  def self.on_message(client, data)
    client.write "echo: #{data}"
  end
end

class UpExample
  def call(env)
    if env['rack.upgrade?'] == :websocket
      env['rack.upgrade'] = EchoSocket
      return [0, {}, []]
    end

    if env['REQUEST_METHOD'] == 'POST' && env['PATH_INFO'] == '/echo'
      input = env['rack.input']
      input.rewind if input.respond_to?(:rewind)
      return text(200, input ? input.read : '')
    end

    if env['PATH_INFO'] == '/'
      return html(200, index_page)
    end

    text(404, "not found\n")
  end

  private

  # In development the page also loads the middleware's live-reload
  # client: the server watches the compiled graph and pushes a reload
  # frame over a WebSocket, so an edit shows up without touching the
  # browser. The channel is dev-only - the middleware neither serves the
  # script nor claims the upgrade in production.
  def index_page
    live = ENV['RACK_ENV'].to_s == 'development' ? %(\n    <script src="/__opal_live__/client.js"></script>) : ''
    <<~PAGE
      <!DOCTYPE html>
      <html>
        <head>
          <title>opal up example</title>
          <!-- compiled from app.rb by the Opal::Assets middleware -->
          <script src="/app.js"></script>#{live}
        </head>
        <body>
          <p>opal up example: POST /echo, a ws to ws://localhost:9292/, and
          this page's browser console says hello from compiled Ruby.</p>
        </body>
      </html>
    PAGE
  end

  def text(status, body)
    [status, { 'content-type' => 'text/plain', 'content-length' => body.bytesize.to_s }, [body]]
  end

  def html(status, body)
    [status, { 'content-type' => 'text/html', 'content-length' => body.bytesize.to_s }, [body]]
  end
end

run UpExample.new
