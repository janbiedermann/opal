# backtick_javascript: true
# await: get_app, run, await
# The `up` command: run a Rack application on the Net::HTTPServer stack,
# through Rack::Handler::Up.
#
# Like tasks/ruby.mjs builds exe/ruby out of this file's sibling ruby.rb,
# tasks/up.mjs builds exe/up out of this file (and tasks/up_exe.mjs the
# single-file executable): a standalone Node.js program bundling the
# corelib, the parser and the compiler, the whole stdlib - the rack
# handler and the Net::HTTPServer stack included - and this script. It
# parses the options, compiles the application's config.ru in this
# process, and serves it, so the app shares this runtime: its requires
# answer from the bundle first, and only files outside it - installed
# gems, -I paths, the current directory - are resolved through the
# RuntimeLoader against $LOAD_PATH and Gem.try_activate, the way
# ruby.rb's loader does it.
#
# The file runs async (docs/async.md): config.ru is compiled with the
# same await-poison on require that exe/ruby gives its script, so an app
# file with an async body finishes before the server starts. The program
# JS goes to JavaScript's eval, not to Kernel#eval - opal-parser's eval
# compiles its argument as Ruby and would parse the compiled JS as a
# source error - and the .await joins its Promise, so UP_APP is read
# only after the whole config.ru ran. An app that raises at its own boot
# is reported by Opal.queue's own catch ($uncaught_exception: full
# backtrace, status 1), the way exe/ruby reports a failing script. The
# whole run chain (run -> get_app) is one async function, so every exit
# path goes through stdlib/await.rb's async Kernel#exit (a direct
# platform exit - the SystemExit raise a plain Kernel#exit throws only
# ever leaves a rejected Promise behind in an async frame), and #run
# rescues the command's problem paths, which must therefore never
# reject: an escaping exception would strand the bundle's boot queue as
# an unhandled rejection. On success the listening socket keeps the
# process up (the bundle carries no trailing ::Kernel.exit, see
# tasks/up/bundle.mjs); on failure the message prints here and the exit
# ends it.
#
# Unlike the original bin/up it can not hand a Gemfile's gems to the
# compiler ahead of time: what an app requires beyond the bundle is
# found through $LOAD_PATH and the gem activation as the app's requires
# run. The vendored ws package is linked into this bundle, so no npm
# install is needed beside the app.
#
# Usage (from the application directory):
#
#   exe/up [options] [config.ru]

require 'opal-parser'
require 'opal/exe/runtime_loader'
require 'await'
require 'rack/handler/up'
require 'optparse'
require 'logger'

module UpCommand
  # A command problem worth explaining, like a missing config.ru; exit
  # status 4, as the original bin/up scripts used.
  class Error < ::StandardError; end

  class << self
    def run
      # the app's requires outside the bundle answer through $LOAD_PATH
      # and the gem activation (runtime_loader.rb, as in ruby.rb)
      RuntimeLoader.install_loader
      @options = get_options
      Rack::Handler::Up.run(get_app, @options)
    rescue UpCommand::Error => e
      warn "up: #{e.message}"
      exit 4
    rescue ::StandardError => e
      # the async run chain must never reject (see the header): an
      # unexpected failure still gets a report and a status, as the
      # queue's uncaught handler would give a synchronous program
      warn "up: #{e.message}"
      exit 1
    end

    # Options are consumed from the front of ARGV; what remains is the
    # config.ru path.
    def get_options
      options = {
        host: '127.0.0.1',
        port: 3000,
      }
      parser = OptionParser.new do |opts|
        opts.banner = 'Usage: up [options] [config.ru]'

        opts.on('-p', '--port PORT', Integer, 'TCP port to listen on, defaults to 3000') do |v|
          options[:port] = v
        end
        opts.on('-b', '--host HOST', 'address to bind, defaults to 127.0.0.1') do |v|
          options[:host] = v
        end
        opts.on('-w', '--workers COUNT', Integer, 'worker processes to fork, 0 runs workers = cpu cores, default is 1') do |v|
          options[:workers] = v
        end
        opts.on('-c', '--cert FILE', 'TLS certificate, starts TLS when given') do |v|
          options[:cert_file] = v
        end
        opts.on('-k', '--key FILE', 'TLS private key') do |v|
          options[:key_file] = v
        end
        opts.on('-a', '--ca FILE', 'TLS certificate chain to hand out') do |v|
          options[:ca_file] = v
        end
        opts.on('-s', '--self-signed', 'start TLS with an unusable self-signed certificate') do
          # the Net::HTTPServer stack has no certificate generator: the
          # flag is parsed for compatibility with the original bin/up and
          # stays without effect until one lands
          options[:self_signed] = true
        end
        opts.on('-P', '--pid FILE', 'write the pid of each listening process to FILE') do |v|
          options[:pid_file] = v
        end
        opts.on('-l', '--log FILE', 'log requests to FILE instead of stderr') do |v|
          options[:log] = v
        end
        opts.on('-v', '--version', 'print the version and exit') do
          puts "up (opal stdlib) #{RUBY_ENGINE_VERSION}"
          exit
        end
        opts.on('-h', '--help', 'print this help and exit') do
          puts opts
          exit
        end
      end
      parser.parse!

      options[:config_ru] = ARGV[0] if ARGV[0]

      if options[:log]
        # (CRuby's Logger LogDevice opens its file with sync = true, so log
        # lines reach disk without a flush; our write buffer needs the same)
        options[:logger] = Logger.new(
          File.open(options[:log], 'a').tap { |f| f.sync = true })
      end
      if options[:pid_file]
        File.write(options[:pid_file], `process.pid.toString()`)
      end
      options
    end

    # The application: config.ru is compiled here, in this process, the
    # way ruby.rb compiles the script it runs - so the requires inside
    # it answer from the bundle first and only then from $LOAD_PATH and
    # the gems an activation puts on it. The wrapper is the one rack's
    # rackup puts around a config.ru; the original's stage-2 esbuild
    # minifier goes: this evals the compiled program directly.
    def get_app
      config_ru = @options[:config_ru] || File.join(Dir.pwd, 'config.ru')
      unless File.file?(config_ru)
        raise UpCommand::Error, "no rackup file at #{config_ru} (name it as an argument or keep a config.ru here)"
      end
      source = File.read(config_ru)
      unless source =~ /^run\s/
        raise UpCommand::Error, "No application defined in #{config_ru} file"
      end

      # rack is not vendored, so its require can not sit in this file as
      # a literal (the builder would ask for it at build time): it runs
      # here, as a computed name, through the loader installed above
      rack_builder = "rack/" + "builder"
      begin
        require rack_builder
      rescue ::LoadError
        raise UpCommand::Error, "rack is not available (a config.ru's bare `run` needs the rack gem): #{config_ru} can require it itself, or install it with `gem install rack`"
      end

      wrapper = <<~RUBY
        UP_APP = Rack::Builder.new do
      #{source}
        end.to_app
      RUBY

      begin
        js = RuntimeLoader.cached_compile(wrapper, { file: config_ru, await: ['require'] })
      rescue Opal::SyntaxError => e
        raise UpCommand::Error, "#{config_ru}: #{e.message}"
      end
      begin
        # JavaScript's eval, String() in JS: a boxed Opal String reaches
        # node's eval as the source; Kernel#eval would compile it as Ruby
        # (see the header). The .await joins the compiled program's
        # Promise (a sync program answers a plain value), so UP_APP is
        # read only once the whole config.ru ran.
        `eval(String(#{js}))`.await
      rescue ::StandardError => e
        # safety net for the synchronous path (an eval failure itself):
        # an app that raises at its own boot is reported by the queue's
        # $uncaught_exception (Opal.queue carries a catch for it) with a
        # full backtrace and status 1 - the way exe/ruby reports a
        # failing script, and like CRuby's rackup
        raise UpCommand::Error, "#{config_ru} failed to load: #{e.message}"
      end
      # the joined eval ran the whole program; UP_APP is its assignment
      Object.const_get(:UP_APP)
    end
  end
end

UpCommand.run
