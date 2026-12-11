# Opal::HtmlReload: a development Rack middleware that watches HTML
# files and makes the open pages reload when one changes. It is the
# page-side twin of the Opal::Assets live channel: an HTML page has no
# compiled module to swap in place, so a change answers the channel's
# reload frame - location.reload() in the browser, and the new bytes
# come through the normal request.
#
# The middleware rides the Assets channel, so the stack needs it (and
# the page its client script):
#
#   use Opal::Assets
#   use Opal::HtmlReload
#
#   <script src="/__opal_live__/client.js"></script>  <!-- dev only -->
#
# Its files are re-globbed and re-statted on the channel's poll, which
# runs only while a page is connected. Options: project_root: (the
# directory the globs run under, Dir.pwd by default - the same rule as
# Opal::Assets) and html: (a glob or a list of globs, **/*.html by
# default). The glob runs again on every poll, so a file created after
# boot is watched too; a very large tree should name narrower globs.
# Outside development - and without a dev Opal::Assets in the stack -
# the middleware answers the app untouched and watches nothing.
#
# exe/up boots this file, like opal/assets, so a config.ru can `use
# Opal::HtmlReload` with no require.

require 'opal/assets'

module Opal
  class HtmlReload
    DEFAULT_GLOBS = ['**/*.html']

    def initialize(app, project_root: nil, html: nil)
      @app = app
      @root = (project_root || Dir.pwd).to_s
      @globs = html.nil? ? DEFAULT_GLOBS : Array(html)
      @development = (ENV['RACK_ENV'] || 'production').to_s == 'development'
      # the last stamps of the watched files; nil until the first pass
      @stamps = nil
      live_attach if @development
    end

    def call(env)
      @app.call(env)
    end

    # What the channel's poll calls: true once per change (an edit, a
    # new file, a removal). The first pass only records the stamps, so
    # a page connecting late is not reloaded for old edits.
    def html_changed?
      fresh = html_stamps
      changed = !@stamps.nil? && fresh != @stamps
      @stamps = fresh
      changed
    end

    private

    # Rack builds the stack inside-out, so this middleware (written
    # after `use Opal::Assets`) initializes BEFORE the channel exists:
    # the watch goes to the pending list either way and a dev Assets
    # adopts it at its own initialize - both orders work.
    def live_attach
      @stamps = html_stamps
      watch = proc { html_changed? }
      channel = Opal::Assets.live_channel
      if channel
        channel.live_attach('html changed', watch)
      else
        Opal::Assets.pending_live_watches << ['html changed', watch]
      end
    end

    def html_stamps
      stamps = {}
      @globs.each do |glob|
        Dir.glob(glob, base: @root).each do |file|
          begin
            stamps[file] = File.mtime(File.join(@root, file)).to_f
          rescue SystemCallError
            # gone between the glob and the stat: the next pass sees it
          end
        end
      end
      stamps
    end
  end
end
