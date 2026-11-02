# frozen_string_literal: true
# await: setup

# Opal: the port's entry point to Bundler. Upstream reaches for a host
# RubyGems wrapper (rubygems_ext), FileUtils, Pathname autoloads, an
# EnvironmentPreserver for the ORIGINAL_ENV constant and the plugin system
# here; the port keeps the requires it has (no plugin system, no environment
# preserving until M8.3's exec) and requires everything eagerly - an
# autoload would leave the constant outside a compiled bundle.
require "rubygems"
require "pathname"
require "fileutils"

require_relative "bundler/version"
require_relative "bundler/errors"
require_relative "bundler/rubygems_ext"
require_relative "bundler/constants"
require_relative "bundler/current_ruby"
require_relative "bundler/match_platform"
require_relative "bundler/match_metadata"
require_relative "bundler/match_remote_metadata"
require_relative "bundler/override"
require_relative "bundler/shared_helpers"
require_relative "bundler/environment_preserver"
require_relative "bundler/dependency"
require_relative "bundler/index"
require_relative "bundler/lazy_specification"
require_relative "bundler/remote_specification"
require_relative "bundler/stub_specification"
require_relative "bundler/endpoint_specification"
require_relative "bundler/materialization"
require_relative "bundler/spec_set"
require_relative "bundler/ui"
require_relative "bundler/uri_normalizer"
require_relative "bundler/uri_credentials_filter"
require_relative "bundler/plugin"
require_relative "bundler/checksum"
require_relative "bundler/ruby_version"
require_relative "bundler/feature_flag"
require_relative "bundler/settings"
require_relative "bundler/rubygems_integration"
require_relative "bundler/source"
require_relative "bundler/source/metadata"
require_relative "bundler/source/path"
require_relative "bundler/source/gemspec"
require_relative "bundler/source/git"
require_relative "bundler/source/rubygems"
require_relative "bundler/source_list"
require_relative "bundler/source_map"
require_relative "bundler/lockfile_parser"
require_relative "bundler/dsl"
require_relative "bundler/definition"
require_relative "bundler/resolver"
require_relative "bundler/gem_version_promoter"
require_relative "bundler/source/rubygems_aggregate"
require_relative "bundler/runtime"
require_relative "bundler/installer"
require_relative "bundler/rubygems_gem_installer"
require_relative "bundler/source/path/installer"
require_relative "bundler/process_lock"

# Bundler provides a consistent environment for Ruby projects by
# tracking and installing the exact gems and versions that are needed.
#
# Bundler is a part of Ruby's standard library.
#
# Bundler is used by creating _gemfiles_ listing all the project dependencies
# and (optionally) their versions and then using
#
#   require 'bundler/setup'
#
# or Bundler.setup to setup environment where only specified gems and their
# specified versions could be used.
#
# See {Bundler documentation}[https://guides.rubygems.org/command-reference/bundle/] for extensive
# documentation on gemfiles creation and Bundler usage.
#
# As a standard library inside project, Bundler could be used for introspection
# of loaded and required modules.
#
module Bundler
  environment_preserver = EnvironmentPreserver.from_env
  ORIGINAL_ENV = environment_preserver.restore
  environment_preserver.replace_with_backup
  SUDO_MUTEX = Thread::Mutex.new

  class << self
    def ui
      (defined?(@ui) && @ui) || (self.ui = UI::Shell.new)
    end

    def ui=(ui)
      Bundler.rubygems.ui = UI::RGProxy.new(ui)
      @ui = ui
    end

    def local_platform
      return Gem::Platform::RUBY if Bundler.settings[:force_ruby_platform]
      Gem::Platform.local
    end

    def generic_local_platform
      Gem::Platform.generic(local_platform)
    end

    def frozen_bundle?
      frozen = Bundler.settings[:frozen]
      return frozen unless frozen.nil?

      Bundler.settings[:deployment]
    end

    # Opal: upstream's reset! also resets the plugin system (not ported) and
    # undoes the RubyGems activation patches (they arrive with M8.3's setup),
    # so reset! is just reset_paths! for now. The path resets matter because
    # specs need to be able to drop the memoized root.
    def reset!
      reset_paths!
    end

    def reset_settings_and_root!
      @settings = nil
      @root = nil
    end

    def reset_paths!
      @bin_path = nil
      @bundle_path = nil
      @configure = nil
      @configured_bundle_path = nil
      @definition = nil
      @load = nil
      @locked_gems = nil
      @root = nil
      @settings = nil
      @setup = nil
      @user_home = nil
    end

    def root
      @root ||= begin
                  SharedHelpers.root
                rescue GemfileNotFound
                  bundle_dir = default_bundle_dir
                  raise GemfileNotFound, "Could not locate Gemfile or .bundle/ directory" unless bundle_dir
                  Pathname.new(File.expand_path("..", bundle_dir))
                end
    end

    def default_gemfile
      SharedHelpers.default_gemfile
    end

    def default_lockfile
      SharedHelpers.default_lockfile
    end

    def default_bundle_dir
      SharedHelpers.default_bundle_dir
    end

    def load
      @load ||= Runtime.new(root, definition)
    end

    # Makes the given groups (all of them when empty) available: the
    # definition is resolved, its specs' load paths are put on $LOAD_PATH and
    # Bundler::Runtime#setup does the rest. Subsequent calls with no groups
    # are a no-op once every group has been set up.
    def setup(*groups)
      # Return if all groups are already loaded
      return @setup if defined?(@setup) && @setup

      configure_custom_gemfile
      definition.validate_runtime!

      SharedHelpers.print_major_deprecations!

      if groups.empty?
        # Load all groups, but only once
        @setup = load.setup
      else
        load.setup(*groups)
      end
    end

    def require(*groups)
      setup(*groups).require(*groups)
    end

    def original_env
      ORIGINAL_ENV.clone
    end

    # @param unlock [Hash, Boolean, nil] Gems that have been requested
    #   to be updated or true if all gems should be updated
    # @param lockfile [Pathname] Path to Gemfile.lock
    # @return [Bundler::Definition]
    def definition(unlock = nil, lockfile = default_lockfile)
      @definition = nil if unlock
      @definition ||= begin
        configure
        Definition.build(default_gemfile, lockfile, unlock)
      end
    end

    # Note that this method `nil`s out the global Definition object, so it
    # should be called first, before you instantiate anything like an
    # `Installer` that'll keep a reference to the old one instead.
    def auto_install
      return unless Bundler.settings[:auto_install]

      begin
        definition.specs
      rescue GemNotFound, GitError
        ui.info "Automatically installing missing gems."
        reset!
        CLI::Install.new({}).run
        reset!
      end
    end

    def configure_custom_gemfile(custom_gemfile = nil)
      custom_gemfile ||= Bundler.settings[:gemfile]

      if custom_gemfile && !custom_gemfile.empty?
        Bundler::SharedHelpers.set_env "BUNDLE_GEMFILE", File.expand_path(custom_gemfile)
        reset_settings_and_root!
      end
    end

    def app_config_path
      if app_config = ENV["BUNDLE_APP_CONFIG"]
        app_config_pathname = Pathname.new(app_config)

        if app_config_pathname.absolute?
          app_config_pathname
        else
        app_config_pathname.expand_path(root)
        end
      else
        root.join(".bundle")
      end
    end

    def settings
      @settings ||= Settings.new(app_config_path)
    rescue GemfileNotFound
      @settings = Settings.new
    end

    def feature_flag
      @feature_flag ||= FeatureFlag.new(Bundler.settings[:simulate_version] || VERSION)
    end

    # Opal: RbConfig is not defined in this runtime, and RUBY_VERSION is what
    # the running interpreter reports, so the scope uses it for the upstream
    # RbConfig::CONFIG["ruby_version"] half.
    def ruby_scope
      "#{Bundler.rubygems.ruby_engine}/#{RUBY_VERSION}"
    end

    def configure
      @configure ||= configure_gem_home_and_path
    end

    # Returns absolute path of where gems are installed on the filesystem.
    def bundle_path
      @bundle_path ||= Pathname.new(configured_bundle_path.path).expand_path(root)
    end

    def create_bundle_path
      mkdir_p(bundle_path) unless bundle_path.exist?

      @bundle_path = bundle_path.realpath
    rescue Errno::EEXIST
      raise PathError, "Could not install to path `#{bundle_path}` " \
        "because a file already exists at that path. Either remove or rename the file so the directory can be created."
    end

    def configured_bundle_path
      @configured_bundle_path ||= Bundler.settings.path.tap(&:validate!)
    end

    # Returns absolute location of where binstubs are installed to.
    def bin_path
      @bin_path ||= begin
        path = Bundler.settings[:bin] || "bin"
        Pathname.new(path).expand_path(root).expand_path
      end
    end

    def which(executable)
      executable_path = find_executable(executable)
      return executable_path if executable_path

      if (paths = ENV["PATH"])
        quote = '"'
        paths.split(File::PATH_SEPARATOR).find do |path|
          path = path[1..-2] if path.start_with?(quote) && path.end_with?(quote)
          executable_path = find_executable(File.expand_path(executable, path))
          return executable_path if executable_path
        end
      end
    end

    def find_executable(path)
      # Opal: upstream builds its candidates from RbConfig's EXECUTABLE_EXTS
      # and EXEEXT - the .bat/.exe family - and the port's platforms are the
      # POSIX ones node runs on, where the bare name is the only candidate.
      extensions = [""]
      candidates = extensions.map {|ext| "#{path}#{ext}" }

      candidates.find {|candidate| File.file?(candidate) && File.executable?(candidate) }
    end

    def git_present?
      return @git_present if defined?(@git_present)
      @git_present = Bundler.which("git")
    end

    def system_bindir
      # Gem.bindir doesn't always return the location that RubyGems will install
      # system binaries. If you put '-n foo' in your .gemrc, RubyGems will
      # install binstubs there instead. Unfortunately, RubyGems doesn't expose
      # that directory at all, so rather than parse .gemrc ourselves, we allow
      # the directory to be set as well, via `bundle config set --local bindir foo`.
      Bundler.settings[:system_bindir] || Bundler.rubygems.gem_bindir
    end

    def use_system_gems?
      configured_bundle_path.use_system_gems?
    end

    def user_bundle_path(dir = "home")
      env_var, fallback = case dir
                          when "home"
                            ["BUNDLE_USER_HOME", proc { Pathname.new(user_home).join(".bundle") }]
                          when "cache"
                            ["BUNDLE_USER_CACHE", proc { user_bundle_path.join("cache") }]
                          when "config"
                            ["BUNDLE_USER_CONFIG", proc { user_bundle_path.join("config") }]
                          when "plugin"
                            ["BUNDLE_USER_PLUGIN", proc { user_bundle_path.join("plugin") }]
                          else
                            raise BundlerError, "Unknown user path requested: #{dir}"
      end
      # `fallback` will already be a Pathname, but Pathname.new() is
      # idempotent so it's OK
      Pathname.new(ENV.fetch(env_var, &fallback))
    end

    def user_cache
      user_bundle_path("cache")
    end

    def preferred_gemfile_name
      Bundler.settings[:init_gems_rb] ? "gems.rb" : "Gemfile"
    end

    def configure_gem_home_and_path(path = bundle_path)
      configure_gem_path
      configure_gem_home(path)
      Bundler.rubygems.clear_paths
    end

    def configure_gem_path
      unless use_system_gems?
        # this needs to be empty string to cause
        # PathSupport.split_gem_path to only load up the
        # Bundler --path setting as the GEM_PATH.
        Bundler::SharedHelpers.set_env "GEM_PATH", ""
      end
    end

    def configure_gem_home(path)
      Bundler::SharedHelpers.set_env "GEM_HOME", path.to_s
    end

    def specs_path
      bundle_path.join("specifications")
    end

    def read_file(file)
      SharedHelpers.filesystem_access(file, :read) do
        File.open(file, "r:UTF-8", &:read)
      end
    end

    def safe_load_marshal(data)
      if Gem.respond_to?(:load_safe_marshal)
        Gem.load_safe_marshal
        begin
          Gem::SafeMarshal.safe_load(data)
        rescue Gem::SafeMarshal::Reader::Error, Gem::SafeMarshal::Visitors::ToRuby::Error => e
          raise MarshalError, "#{e.class}: #{e.message}"
        end
      else
        load_marshal(data, marshal_proc: SafeMarshal.proc)
      end
    end

    def load_gemspec(file, validate = false)
      @gemspec_cache ||= {}
      key = File.expand_path(file)
      @gemspec_cache[key] ||= load_gemspec_uncached(file, validate)
      # Protect against caching side-effected gemspecs by returning a
      # new instance each time.
      @gemspec_cache[key]&.dup
    end

    def load_gemspec_uncached(file, validate = false)
      path = Pathname.new(file).expand_path
      contents = read_file(path.to_s)
      spec = eval_gemspec(path, contents)
      return unless spec
      spec.loaded_from = path.to_s
      Bundler.rubygems.validate(spec) if validate
      spec
    end

    def clear_gemspec_cache
      @gemspec_cache = {}
    end

    def user_home
      @user_home ||= begin
        home = Bundler.rubygems.user_home
        bundle_home = home ? File.join(home, ".bundle") : nil

        warning = if home.nil?
          "Your home directory is not set."
        elsif !File.directory?(home)
          "`#{home}` is not a directory."
        elsif !File.writable?(home) && (!File.directory?(bundle_home) || !File.writable?(bundle_home))
          "`#{home}` is not writable."
        end

        if warning
          Bundler.ui.warn "#{warning}\n"
          user_home = tmp_home_path
          Bundler.ui.warn "Bundler will use `#{user_home}' as your home directory temporarily.\n"
          user_home
        else
          Pathname.new(home)
        end
      end
    end

    def tmp_home_path
      Kernel.send(:require, "tmpdir")
      SharedHelpers.filesystem_access(Dir.tmpdir) do
        path = Bundler.tmp
        at_exit { Bundler.rm_rf(path) }
        path
      end
    end

    def tmp(name = Process.pid.to_s)
      Kernel.send(:require, "tmpdir")
      Pathname.new(Dir.mktmpdir(["bundler", name]))
    end

    def rm_rf(path)
      FileUtils.remove_entry_secure(path) if path && File.exist?(path)
    end

    def mkdir_p(path)
      SharedHelpers.filesystem_access(path, :create) do |p|
        FileUtils.mkdir_p(p)
      end
    end

    def locked_gems
      @locked_gems ||=
        if defined?(@definition) && @definition
          definition.locked_gems
        elsif Bundler.default_lockfile.file?
          lock = Bundler.read_file(Bundler.default_lockfile)
          LockfileParser.new(lock)
        end
    end

    def app_cache(custom_path = nil)
      path = custom_path || root
      Pathname.new(path).join(Bundler.settings.app_cache_path)
    end

    def eval_yaml_gemspec(path, contents)
      # Opal: psych is not vendored; the port's Gem::Specification.from_yaml
      # parses through the ported Gem::YAMLSerializer instead, which is what
      # upstream reaches for after loading psych anyway.
      Gem::Specification.from_yaml(contents)
    end

    def eval_gemspec(path, contents)
      if contents.start_with?("---") # YAML header
        eval_yaml_gemspec(path, contents)
      else
        # Eval the gemspec from its parent directory, because some gemspecs
        # depend on "./" relative paths. The caller expands `path` first,
        # expanding it here would resolve against the gemspec directory once
        # the chdir is active.
        SharedHelpers.chdir(path.dirname.to_s) do
          # Opal: the upstream Ruby::Box branch picks a binding inside a
          # Box; Opal has no Ruby::Box, so the port always takes the plain
          # TOPLEVEL_BINDING path. eval needs the parser provisioned, and the
          # require is dynamic so bundles that never eval stay without it.
          # Kernel.require spelled as it is upstream (637's psych): this is
          # the singleton scope, where the bare name finds Bundler.require.
          Kernel.require "opal-parser"
          eval(contents, TOPLEVEL_BINDING.dup, path.to_s)
        end
      end
    rescue ScriptError, StandardError => e
      msg = "There was an error while loading `#{path.basename}`: #{e.message}"

      raise GemspecError, Dsl::DSLError.new(msg, path.to_s, e.backtrace, contents)
    end
  end
end
