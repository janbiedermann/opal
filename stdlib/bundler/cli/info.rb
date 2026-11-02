# frozen_string_literal: true
# await: spec_for_gem, lock, specs

module Bundler
  class CLI::Info
    attr_reader :gem_name, :options
    def initialize(options, gem_name)
      @options = options
      @gem_name = gem_name
    end

    def run
      # Opal (async pass): see the same switch in bundler/cli/show.rb#run -
      # the lock read joins the async resolver and must stay silenced.
      ui = Bundler.ui
      old_level = ui.level
      ui.level = "silent"
      begin
        Bundler.definition.validate_runtime!
        Bundler.load.lock.__await__
      ensure
        ui.level = old_level
      end

      spec = spec_for_gem(gem_name).__await__

      if spec
        return print_gem_path(spec) if @options[:path]
        return print_gem_version(spec) if @options[:version]
        print_gem_info(spec)
      end
    end

    private

    def spec_for_gem(name)
      Bundler::CLI::Common.select_spec_with_match_type(name, options)
    end

    def print_gem_version(spec)
      Bundler.ui.info spec.version.to_s
    end

    def print_gem_path(spec)
      name = spec.name
      if name == "bundler"
        # Opal: show's bundler path, the executable that answers (bundler is
        # compiled into it) rather than __dir__ of a compiled bundle (see
        # cli/show.rb).
        path = Bundler::SharedHelpers.program_path || File.expand_path("../../..", __dir__)
      else
        path = spec.full_gem_path
        if spec.installation_missing?
          return Bundler.ui.warn "The gem #{name} is missing. It should be installed at #{path}, but was not found"
        end
      end

      Bundler.ui.info path
    end

    def print_gem_info(spec)
      metadata = spec.metadata
      name = spec.name
      # Opal: the Reverse Dependencies walk below reads Definition#specs,
      # which joins the async index; the memo is read once, awaited, here.
      reverse_deps = gem_dependencies.__await__
      # Opal: corelib's String#<< raises rather than mutating, so this
      # builder concatenates; the answer is upstream's line for line.
      gem_info = String.new
      gem_info += "  * #{name} (#{spec.version}#{spec.git_version})\n"
      gem_info += "\tSummary: #{spec.summary}\n" if spec.summary
      gem_info += "\tHomepage: #{spec.homepage}\n" if spec.homepage
      gem_info += "\tDocumentation: #{metadata["documentation_uri"]}\n" if metadata.key?("documentation_uri")
      gem_info += "\tSource Code: #{metadata["source_code_uri"]}\n" if metadata.key?("source_code_uri")
      gem_info += "\tFunding: #{metadata["funding_uri"]}\n" if metadata.key?("funding_uri")
      gem_info += "\tWiki: #{metadata["wiki_uri"]}\n" if metadata.key?("wiki_uri")
      gem_info += "\tChangelog: #{metadata["changelog_uri"]}\n" if metadata.key?("changelog_uri")
      gem_info += "\tBug Tracker: #{metadata["bug_tracker_uri"]}\n" if metadata.key?("bug_tracker_uri")
      gem_info += "\tMailing List: #{metadata["mailing_list_uri"]}\n" if metadata.key?("mailing_list_uri")
      gem_info += "\tPath: #{spec.full_gem_path}\n"
      gem_info += "\tDefault Gem: yes\n" if spec.respond_to?(:default_gem?) && spec.default_gem?
      gem_info += "\tReverse Dependencies: \n\t\t#{reverse_deps.join("\n\t\t")}" if reverse_deps.any?

      if name != "bundler" && spec.installation_missing?
        return Bundler.ui.warn "The gem #{name} is missing. Gemspec information is still available though:\n#{gem_info}"
      end

      Bundler.ui.info gem_info
    end

    def gem_dependencies
      @gem_dependencies ||= Bundler.definition.specs.filter_map do |spec|
        dependency = spec.dependencies.find {|dep| dep.name == gem_name }
        next unless dependency
        "#{spec.name} (#{spec.version}) depends on #{gem_name} (#{dependency.requirements_list.join(", ")})"
      end.sort
    end
  end
end
