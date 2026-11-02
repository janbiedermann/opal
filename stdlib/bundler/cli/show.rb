# frozen_string_literal: true
# await: specs, spec_for_gem

module Bundler
  class CLI::Show
    attr_reader :options, :gem_name, :latest_specs
    def initialize(options, gem_name)
      @options = options
      @gem_name = gem_name
      @verbose = options[:verbose]
      @latest_specs = fetch_latest_specs if @verbose
    end

    def run
      # Opal (async pass): the lock read joins the async resolver (whose
      # "Resolving dependencies..." report must stay silenced); the UI level
      # wrappers are sync frames, so the level is switched around the joined
      # reads here rather than through the silence block.
      ui = Bundler.ui
      old_level = ui.level
      ui.level = "silent"
      begin
        Bundler.definition.validate_runtime!
        Bundler.load.lock.__await__
      ensure
        ui.level = old_level
      end

      if gem_name
        if gem_name == "bundler"
          # Opal: upstream expands __dir__ inside the installed bundler gem;
          # a compiled bundle names no directory and carries no checkout, so
          # the port names the executable that answers - bundler is compiled
          # into it.
          path = Bundler::SharedHelpers.program_path || File.expand_path("../../..", __dir__)
        else
          # Opal (async pass): spec_for_gem walks the resolved specs (an async
          # memo joining the resolver's report); join it so the report stays
          # inside the silenced frame above.
          spec = spec_for_gem(gem_name).__await__
          return unless spec
          path = spec.full_gem_path
          unless File.directory?(path)
            return Bundler.ui.warn "The gem #{gem_name} is missing. It should be installed at #{path}, but was not found"
          end
        end
        return Bundler.ui.info(path)
      end

      if options[:paths]
        Bundler.load.specs.sort_by(&:name).map do |s|
          Bundler.ui.info s.full_gem_path
        end
      else
        Bundler.ui.info "Gems included by the bundle:"
        Bundler.load.specs.sort_by(&:name).each do |s|
          desc = "  * #{s.name} (#{s.version}#{s.git_version})"
          if @verbose
            latest = latest_specs.find {|l| l.name == s.name }
            Bundler.ui.info <<~END
              #{desc.lstrip}
              \tSummary:  #{s.summary || "No description available."}
              \tHomepage: #{s.homepage || "No website available."}
              \tStatus:   #{outdated?(s, latest) ? "Outdated - #{s.version} < #{latest.version}" : "Up to date"}
            END
          else
            Bundler.ui.info desc
          end
        end
      end
    end

    private

    def spec_for_gem(name)
      Bundler::CLI::Common.select_spec_with_match_type(name, options)
    end

    # Opal: like bare `bundle lock`, the remote specs this outdated check
    # fetches wait for M8.4: `bundle show --verbose` walks into that seam
    # (definition.remotely! reaches the unported Remote/Fetcher pair).
    def fetch_latest_specs
      definition = Bundler.definition(true)
      Bundler.ui.info "Fetching remote specs for outdated check...\n\n"
      Bundler.ui.silence { definition.remotely! }
      Bundler.reset!
      definition.specs
    end

    def outdated?(current, latest)
      return false unless latest
      Gem::Version.new(current.version) < Gem::Version.new(latest.version)
    end
  end
end
