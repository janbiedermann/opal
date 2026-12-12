# Opal::HtmlReload: a development Rack middleware that watches HTML
# files and makes the open pages reload when one changes. It is the
# page-side twin of the Opal::Assets live channel: an HTML page has no
# compiled module to swap in place, so a change answers the channel's
# reload frame - location.reload() in the browser, and the new bytes
# come through the normal request.
#
# The middleware rides the Assets channel, and the channel is
# development-only, so the honest config.ru guards the use:
#
#   use Opal::Assets
#   use Opal::HtmlReload if (ENV['RACK_ENV'] || 'production') != 'production'
#
#   <script src="/__opal_live__/client.js"></script>  <!-- dev only -->
#
# The two failure paths are loud, not silent: loaded in production,
# where it could never reload anything, the middleware says so once at
# boot (a warning on stderr) instead of watching files in silence;
# loaded in development WITHOUT Opal::Assets, the first request raises
# and names the middleware and the client script it needs. (The
# channel itself connects at build time in either `use` order: if no
# channel exists yet this middleware simply queues, and a dev
# Opal::Assets adopts it from the queue - Rack builds the stack
# inside-out, so a middleware written second initializes first.)
#
# Its files are re-globbed and re-statted on the channel's poll, which
# runs only while a page is connected. Options: project_root: (the
# directory the globs run under, Dir.pwd by default - the same rule as
# Opal::Assets) and html: (a glob or a list of globs, **/*.html by
# default). The glob runs again on every poll, so a file created after
# boot is watched too; a very large tree should name narrower globs.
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
      @env = (ENV['RACK_ENV'] || 'production').to_s
      @development = @env == 'development'
      # the last stamps of the watched files; nil until the first pass
      @stamps = nil
      @attached = false
      if @development
        live_attach
      else
        # not a silent no-op: say what this line cannot do in this
        # environment, and how to stop loading a line that does nothing
        warn 'Opal::HtmlReload: live HTML reload is development-only, ' \
          "and does nothing with RACK_ENV=#{@env}; drop the " \
          '`use Opal::HtmlReload` line or guard it: use ' \
          "Opal::HtmlReload if (ENV['RACK_ENV'] || 'production') " \
          "!= 'production'"
      end
    end

    def call(env)
      # by the first request the whole stack is built: still un-joined
      # here means the stack really has no dev Opal::Assets, and
      # watching files whose changes could reach no page is a broken
      # dev loop - so this fails loudly, with the fix in the message
      unless @attached || !@development
        channel = Opal::Assets.live_channel
        if channel
          # only reachable if the Assets came up between build and the
          # first request (a programmatic stack): join it now
          attach('html changed', channel)
        else
          raise 'Opal::HtmlReload needs the Opal::Assets middleware: it ' \
            'watches HTML files, but pushes its reloads through the ' \
            'Assets live channel. Add `use Opal::Assets` to the stack ' \
            '(either order works) and load the channel client script, ' \
            '/__opal_live__/client.js, in the page.'
        end
      end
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

    # Join the channel. Public on purpose: a dev Opal::Assets calls it
    # with this watcher as receiver when it adopts it from the pending
    # list (the inside-out build order). html_changed? is what the
    # channel's poll calls.
    def attach(reason, channel)
      @stamps = html_stamps
      channel.live_attach(reason, proc { html_changed? })
      @attached = true
    end

    private

    def live_attach
      channel = Opal::Assets.live_channel
      if channel
        attach('html changed', channel)
      else
        # the build order is handled at adoption; a stack with NO
        # Opal::Assets at all is reported at the first request
        Opal::Assets.pending_live_watches << [self, 'html changed']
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
