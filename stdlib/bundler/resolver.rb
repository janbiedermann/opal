# frozen_string_literal: true
# await: specs, solve, setup_solver, prepare_dependencies, find_names_to_relax, versions_for, select_all_versions, all_versions_for, all_specs_for, sorted_versions_for, all_versions_memo, filtered_versions_for, filter_invalid_self_dependencies, dependencies_for_package, cached_dependencies_for, base_requirements, to_specs, raise_not_found!, raise_all_versions_filtered_out!, raise_incomplete!, dependency_api_available?, merge

module Bundler
  #
  # This class implements the interface needed by PubGrub for resolution. It is
  # equivalent to the `PubGrub::BasicPackageSource` class provided by PubGrub by
  # default and used by the most simple PubGrub consumers.
  #
  class Resolver
    # Opal: no vendored copy here; the port's Gem::PubGrub (M3) is loaded
    # through the rubygems bootstrap of the same name - upstream 4.1's
    # vendored_pub_grub.rb does the same delegation.
    require "rubygems/vendored_pub_grub"
    require_relative "resolver/base"
    require_relative "resolver/candidate"
    require_relative "resolver/incompatibility"
    require_relative "resolver/root"
    require_relative "resolver/strategy"

    attr_reader :cooldown_skipped

    def initialize(base, gem_version_promoter, most_specific_locked_platform = nil)
      @source_requirements = base.source_requirements
      @base = base
      @gem_version_promoter = gem_version_promoter
      @most_specific_locked_platform = most_specific_locked_platform
      @cooldown_skipped = []
      @cooldown_skipped_specs = {}
    end

    def start
      @requirements = @base.requirements
      @packages = @base.packages

      root, logger = setup_solver

      Bundler.ui.info "Resolving dependencies...", true

      solve_versions(root: root, logger: logger).__await__
    end

    def setup_solver
      root = Resolver::Root.new(name_for_explicit_dependency_source)
      root_version = Resolver::Candidate.new(0)

      @cooldown_skipped_specs = {}

      # Opal: the default-proc memos upstream keeps here run inside Hash#[],
      # where no await can sit (the spec search and the version lists reach
      # the network through Source#specs), so the memos are the explicit
      # *_for methods below over plain hashes.
      @all_specs = {}
      @all_versions = {}
      @sorted_versions = {}
      @cached_dependencies = {}

      @sorted_versions[root] = [root_version]

      root_dependencies = prepare_dependencies(@requirements, @packages)

      @cached_dependencies[root] = { root_version => root_dependencies }

      logger = Bundler::UI::Shell.new
      logger.level = debug? ? "debug" : "warn"

      [root, logger]
    end

    # Opal: Source#specs awaits the remote index, so the search runs in this
    # async frame and the ||= memo keeps the Index result, never a Promise.
    def all_specs_for(name)
      @all_specs[name] ||= begin
        source = source_for(name)
        matches = source.specs.search(name)

        # Don't bother to check for circular deps when no dependency API are
        # available, since it's too slow to be usable. That edge case won't work
        # but resolution other than that should work fine and reasonably fast.
        if source.respond_to?(:dependency_api_available?) && source.dependency_api_available?
          matches = filter_invalid_self_dependencies(matches, name)
        end

        matches.sort_by {|s| [s.version, s.platform.to_s] }
      end
    end

    def all_versions_memo(package)
      @all_versions[package] ||= all_versions_for(package)
    end

    def sorted_versions_for(package)
      @sorted_versions[package] ||= filtered_versions_for(package).sort
    end

    def dependencies_for_package(package)
      @cached_dependencies[package] ||= {}
    end

    def cached_dependencies_for(package, version)
      deps_by_version = dependencies_for_package(package)
      deps_by_version[version] ||= begin
        # Opal: an EndpointSpecification's dependencies are local, a
        # RemoteSpecification's come through the (async) quick fetch.
        deps = version.dependencies.__await__.reject {|d| d.name == package.name }
        deps = Override.rewrite_dependencies(@base.overrides, package.name, deps)
        deps = apply_metadata_overrides(deps, package.name)
        to_dependency_hash(deps, @packages)
      end
    end

    def solve_versions(root:, logger:)
      solver = Gem::PubGrub::VersionSolver.new(source: self, root: root, strategy: Strategy.new(self), logger: logger)
      result = solver.solve
      # Opal (async pass): Candidate#to_specs joins the async quick fetch for
      # the spec dependencies, and a flat_map block around it would be an
      # async arrow flat_map never joins, so this walk is an index loop.
      resolved_specs = []
      decisions = result.to_a
      i = 0
      while i < decisions.length
        package, version = decisions[i]
        i += 1
        resolved_specs.concat(version.to_specs(package, @most_specific_locked_platform))
      end
      check_replaced_gems(resolved_specs)
      Override.attach(resolved_specs, @base.overrides)
      spec_set = SpecSet.new(resolved_specs).specs_with_additional_variants_from(@base.locked_specs).__await__
      @cooldown_skipped = cooldown_skipped_summary(spec_set)
      spec_set
    rescue Gem::PubGrub::SolveFailure => e
      incompatibility = e.incompatibility

      names_to_unlock, names_to_allow_prereleases_for, names_to_allow_remote_specs_for, extended_explanation = find_names_to_relax(incompatibility)

      names_to_relax = names_to_unlock + names_to_allow_prereleases_for + names_to_allow_remote_specs_for

      if names_to_relax.any?
        if names_to_unlock.any?
          Bundler.ui.debug "Found conflicts with locked dependencies. Will retry with #{names_to_unlock.join(", ")} unlocked...", true

          @base.unlock_names(names_to_unlock)
        end

        if names_to_allow_prereleases_for.any?
          Bundler.ui.debug "Found conflicts with dependencies with prereleases. Will retry considering prereleases for #{names_to_allow_prereleases_for.join(", ")}...", true

          @base.include_prereleases(names_to_allow_prereleases_for)
        end

        if names_to_allow_remote_specs_for.any?
          Bundler.ui.debug "Found conflicts with local versions of #{names_to_allow_remote_specs_for.join(", ")}. Will retry considering remote versions...", true

          @base.include_remote_specs(names_to_allow_remote_specs_for)
        end

        root, logger = setup_solver

        Bundler.ui.debug "Retrying resolution...", true
        retry
      end

      explanation = e.message

      # Opal: no mutable String#<<, the message concatenates.
      if extended_explanation
        explanation += "\n\n"
        explanation += extended_explanation
      end

      override_summary = override_diagnostic_summary
      explanation += override_summary if override_summary

      raise SolveFailure.new(explanation)
    end

    # A replacement is only useful when it provides the files of the gem it
    # replaces, so the two cannot be loaded side by side.
    def check_replaced_gems(specs)
      names = specs.map(&:name)

      @base.overrides.each do |override|
        next unless override.from && override.operation
        next unless names.include?(override.target) && names.include?(override.operation)
        next unless specs.any? {|s| s.name == override.from && s.dependencies.any? {|d| d.name == override.target } }

        dependents = specs.select do |spec|
          Override.rewrite_dependencies(@base.overrides, spec.name, spec.dependencies).any? {|d| d.name == override.target }
        end.map(&:name).uniq

        lines = ["#{override} would leave both #{override.target} and #{override.operation} in the bundle because #{override.target} is still required by:"]
        lines << "  the Gemfile" if @base.requirements.any? {|d| d.name == override.target }
        lines.concat(dependents.map {|name| "  #{name}" })
        if dependents.any?
          lines << "Replace it for each of them, for example:"
          lines << "  #{Override.new(override.target, :to, override.operation, from: dependents.first)}"
        end
        raise GemfileError, lines.join("\n")
      end
    end

    def override_diagnostic_summary
      return nil if @base.overrides.empty?

      lines = ["Bundler applied the following overrides while resolving:"]
      @base.overrides.each do |override|
        lines << "  #{override}"
      end
      "\n\n#{lines.join("\n")}"
    end

    def find_names_to_relax(incompatibility)
      names_to_unlock = []
      names_to_allow_prereleases_for = []
      names_to_allow_remote_specs_for = []
      extended_explanation = nil

      while incompatibility.conflict?
        cause = incompatibility.cause
        incompatibility = cause.incompatibility

        # Opal: the all_specs memo read awaits the source index, so the
        # terms.each block becomes an index loop in this async frame.
        terms = incompatibility.terms
        t = 0
        while t < terms.length
          term = terms[t]
          t += 1
          package = term.package
          name = package.name

          if base_requirements[name]
            names_to_unlock << name
          elsif package.ignores_prereleases? && all_specs_for(name).any? {|s| s.version.prerelease? }
            names_to_allow_prereleases_for << name
          elsif package.prefer_local? && all_specs_for(name).any? {|s| !s.is_a?(StubSpecification) }
            names_to_allow_remote_specs_for << name
          end

          no_versions_incompat = [cause.incompatibility, cause.satisfier].find {|incompat| incompat.cause.is_a?(Gem::PubGrub::Incompatibility::NoVersions) }
          next unless no_versions_incompat

          extended_explanation = no_versions_incompat.extended_explanation
        end
      end

      [names_to_unlock.uniq, names_to_allow_prereleases_for.uniq, names_to_allow_remote_specs_for.uniq, extended_explanation]
    end

    def parse_dependency(package, dependency)
      range = if repository_for(package).is_a?(Source::Gemspec)
        Gem::PubGrub::VersionRange.any
      else
        requirement_to_range(dependency)
      end

      Gem::PubGrub::VersionConstraint.new(package, range: range)
    end

    def versions_for(package, range = VersionRange.any)
      range.select_versions(sorted_versions_for(package))
    end

    def no_versions_incompatibility_for(package, unsatisfied_term)
      cause = Gem::PubGrub::Incompatibility::NoVersions.new(unsatisfied_term)
      name = package.name
      constraint = unsatisfied_term.constraint
      constraint_string = constraint.constraint_string
      requirements = constraint_string.split(" OR ").map {|req| Gem::Requirement.new(req.split(",")) }

      if name == "bundler" && bundler_pinned_to_current_version?
        custom_explanation = "the current Bundler version (#{Bundler::VERSION}) does not satisfy #{constraint}"
        extended_explanation = bundler_not_found_message(requirements)
      else
        specs_matching_other_platforms = filter_matching_specs(all_specs_for(name), requirements)

        platforms_explanation = specs_matching_other_platforms.any? ? " for any resolution platforms (#{package.platforms.join(", ")})" : ""
        custom_explanation = "#{constraint} could not be found in #{repository_for(package)}#{platforms_explanation}"
        if hint = cooldown_hint(specs_matching_other_platforms)
          custom_explanation += " (#{hint})"
        end

        label = "#{name} (#{constraint_string})"
        extended_explanation = other_specs_matching_message(specs_matching_other_platforms, label) if specs_matching_other_platforms.any?
      end

      Incompatibility.new([unsatisfied_term], cause: cause, custom_explanation: custom_explanation, extended_explanation: extended_explanation)
    end

    def debug?
      ENV["BUNDLER_DEBUG_RESOLVER"] ||
        ENV["BUNDLER_DEBUG_RESOLVER_TREE"] ||
        ENV["DEBUG_RESOLVER"] ||
        ENV["DEBUG_RESOLVER_TREE"] ||
        false
    end

    def incompatibilities_for(package, version)
      package_deps = dependencies_for_package(package)
      sorted_versions = sorted_versions_for(package)
      # Opal: computing one version's dependencies can await (a
      # RemoteSpecification's come over the network), and a map block around
      # it would be an async arrow map never joins, so this walk keeps the
      # block's body inline in this async frame, as an index loop.
      self_deps = cached_dependencies_for(package, version).to_a
      out = []
      j = 0
      while j < self_deps.length
        dep_package, dep_constraint = self_deps[j]
        low = high = sorted_versions.index(version)

        # find version low such that all >= low share the same dep
        while low > 0 && cached_dependencies_for(package, sorted_versions[low - 1])[dep_package] == dep_constraint
          low -= 1
        end
        low =
          if low == 0
            nil
          else
            sorted_versions[low]
          end

        # find version high such that all < high share the same dep
        while high < sorted_versions.length && cached_dependencies_for(package, sorted_versions[high])[dep_package] == dep_constraint
          high += 1
        end
        high =
          if high == sorted_versions.length
            nil
          else
            sorted_versions[high]
          end

        range = Gem::PubGrub::VersionRange.new(min: low, max: high, include_min: !low.nil?)

        self_constraint = Gem::PubGrub::VersionConstraint.new(package, range: range)

        dep_term = Gem::PubGrub::Term.new(dep_constraint, false)
        self_term = Gem::PubGrub::Term.new(self_constraint, true)

        custom_explanation = if dep_package.meta? && package.root?
          "current #{dep_package} version is #{dep_constraint.constraint_string}"
        end

        out << Gem::PubGrub::Incompatibility.new([self_term, dep_term], cause: :dependency, custom_explanation: custom_explanation)
        j += 1
      end
      out
    end

    def all_versions_for(package)
      name = package.name
      results = (@base[name] + filter_specs(all_specs_for(name), package)).uniq {|spec| [spec.version.hash, spec.platform, spec.content_address] }

      if name == "bundler" && !bundler_pinned_to_current_version?
        bundler_spec = Gem.loaded_specs["bundler"]
        results << bundler_spec if bundler_spec
      end

      locked_requirement = base_requirements[name]
      results = filter_matching_specs(results, locked_requirement) if locked_requirement

      # Opal: SpecGroup#merge reads #dependencies, which awaits the quick
      # fetch for a RemoteSpecification, so this walk is an index loop in
      # this async frame (the reduce block would be an async arrow
      # Enumerable never joins).
      groups = []
      version_groups = results.group_by(&:version).to_a
      g = 0
      while g < version_groups.length
        version, specs = version_groups[g]
        g += 1
        platform_specs = package.platform_specs(specs)

        # If package is a top-level dependency,
        #   candidate is only valid if there are matching versions for all resolution platforms.
        #
        # If package is not a top-level deependency,
        #   then it's not necessary that it has matching versions for all platforms, since it may have been introduced only as
        #   a dependency for a platform specific variant, so it will only need to have a valid version for that platform.
        #
        if package.top_level?
          next if platform_specs.any?(&:empty?)
        else
          next if platform_specs.all?(&:empty?)
        end

        ruby_specs = MatchPlatform.select_best_platform_match(specs, Gem::Platform::RUBY)
        ruby_group = Resolver::SpecGroup.new(ruby_specs)

        unless ruby_group.empty?
          p = 0
          while p < platform_specs.length
            ruby_group.merge(Resolver::SpecGroup.new(platform_specs[p]))
            p += 1
          end

          groups << Resolver::Candidate.new(version, group: ruby_group, priority: -1)
          next if package.force_ruby_platform?
        end

        platform_specs = platform_specs.flatten.uniq
        platform_group = Resolver::SpecGroup.new((platform_specs + ruby_specs).uniq)
        next if platform_group == ruby_group

        groups << Resolver::Candidate.new(version, group: platform_group, priority: 1)

        platform_only_group = Resolver::SpecGroup.new(platform_specs)
        groups << Resolver::Candidate.new(version, group: platform_only_group, priority: 0) unless platform_only_group == platform_group
      end
      groups
    end

    def source_for(name)
      @source_requirements[name] || @source_requirements[:default]
    end

    def default_bundler_source
      @source_requirements[:default_bundler]
    end

    def bundler_pinned_to_current_version?
      !default_bundler_source.nil?
    end

    def name_for_explicit_dependency_source
      Bundler.default_gemfile.basename.to_s
    rescue StandardError
      "Gemfile"
    end

    def raise_incomplete!(incomplete_specs)
      raise_not_found!(@base.get_package(incomplete_specs.first.name))
    end

    def sort_versions_by_preferred(package, versions)
      @gem_version_promoter.sort_versions(package, versions)
    end

    private

    def raise_not_found!(package)
      name = package.name
      source = source_for(name)
      specs = all_specs_for(name)
      matching_part = name
      requirement_label = SharedHelpers.pretty_dependency(package.dependency)
      cache_message = begin
                          " or in gems cached in #{Bundler.settings.app_cache_path}" if Bundler.app_cache.exist?
                        rescue GemfileNotFound
                          nil
                        end
      specs_matching_requirement = filter_matching_specs(specs, package.dependency.requirement)

      not_found_message = if specs_matching_requirement.any?
        specs = specs_matching_requirement
        matching_part = requirement_label
        platforms = package.platforms

        if platforms.size == 1
          "Could not find gem '#{requirement_label}' with platform '#{platforms.first}'"
        else
          "Could not find gems matching '#{requirement_label}' valid for all resolution platforms (#{platforms.join(", ")})"
        end
      else
        "Could not find gem '#{requirement_label}'"
      end

      # Opal: no mutable String#<<, the message concatenates.
      message = String.new("#{not_found_message} in #{source}#{cache_message}.\n")

      if specs.any?
        message += "\n#{other_specs_matching_message(specs, matching_part)}"
      end

      if hint = cooldown_hint(specs_matching_requirement)
        message += "\n\n#{hint}."
      end

      if specs_matching_requirement.any? && (hint = platform_mismatch_hint)
        message += "\n\n#{hint}"
      end

      raise GemNotFound, message
    end

    def platform_mismatch_hint
      locked_platforms = Bundler.locked_gems&.platforms
      return unless locked_platforms

      local_platform = Bundler.local_platform
      return if locked_platforms.include?(local_platform)
      return if locked_platforms.any? {|p| p == Gem::Platform::RUBY }

      "Your current platform (#{local_platform}) is not included in the lockfile's platforms (#{locked_platforms.join(", ")}). " \
        "Add the current platform to the lockfile with\n`bundle lock --add-platform #{local_platform}` and try again."
    rescue GemfileNotFound
      nil
    end

    def filtered_versions_for(package)
      @gem_version_promoter.filter_versions(package, all_versions_memo(package))
    end

    def raise_all_versions_filtered_out!(package)
      level = @gem_version_promoter.level
      name = package.name
      locked_version = package.locked_version
      requirement = package.dependency

      raise GemNotFound,
        "#{name} is locked to #{locked_version}, while Gemfile is requesting #{requirement}. " \
        "--strict --#{level} was specified, but there are no #{level} level upgrades from #{locked_version} satisfying #{requirement}, so version solving has failed"
    end

    def filter_matching_specs(specs, requirements)
      Array(requirements).flat_map do |requirement|
        specs.select {| spec| requirement_satisfied_by?(requirement, spec) }
      end
    end

    def filter_specs(specs, package)
      filter_remote_specs(filter_cooldown(filter_prereleases(specs, package)), package)
    end

    def filter_prereleases(specs, package)
      return specs unless package.ignores_prereleases? && specs.size > 1

      specs.reject {|s| s.version.prerelease? }
    end

    def filter_cooldown(specs)
      return specs if specs.empty?
      excluded_versions = cooldown_excluded_versions(specs)
      return specs if excluded_versions.empty?
      specs.reject {|s| excluded_versions.include?([s.name, s.version]) }
    end

    def cooldown_excluded_versions(specs)
      excluded = {}
      specs.each do |spec|
        next unless cooldown_excluded?(spec)
        excluded[[spec.name, spec.version]] = true
        (@cooldown_skipped_specs ||= {})[[spec.name, spec.version]] ||= spec
      end
      excluded
    end

    def cooldown_hint(specs)
      excluded_versions = cooldown_excluded_versions(specs)
      return nil if excluded_versions.empty?
      "#{excluded_versions.size} version#{"s" if excluded_versions.size > 1} excluded by the cooldown setting; pass `--cooldown 0` to bypass"
    end

    def cooldown_excluded?(spec)
      return false unless spec.respond_to?(:created_at) && spec.created_at
      return false unless spec.respond_to?(:remote) && spec.remote
      days = spec.remote.effective_cooldown
      return false if days.nil? || days <= 0
      return false if locked_by_lockfile?(spec)
      (cooldown_now - spec.created_at) < (days * 86_400)
    end

    # A version already written to the lockfile has been adopted, and cooldown
    # only governs the adoption of *new* versions, so it must never retract one
    # the lockfile already pins. Keying this off the locked specs rather than the
    # prevent-downgrade floor matters because that floor is absent on resolutions
    # that re-pick a gem from scratch: the auxiliary full update run to compute
    # `--update` targets, and the from-scratch retries after a conflict unlocks a
    # gem. In those passes the locked version is the only candidate, so filtering
    # it out makes an unrelated operation impossible whenever every published
    # version matching the requirement sits inside the cooldown window.
    #
    # Gems named on a `bundle update GEM` command are the exception: the user
    # asked to move them, so they stay subject to cooldown and a locked-but-fresh
    # release is pushed back to an older one (or fails loudly when none exists).
    def locked_by_lockfile?(spec)
      return false unless defined?(@base) && @base
      return false if @base.explicitly_unlocked?(spec.name)
      @base.locked_specs[spec.name].any? {|locked| locked.version == spec.version }
    end

    def cooldown_now
      @cooldown_now ||= Time.now
    end

    # Reports, per gem, the newest version that cooldown kept out of a
    # successful resolution. A skipped version is only worth reporting when it
    # is newer than the resolved version and satisfies every requirement the
    # final resolution places on that gem, so we don't claim a version the
    # resolver could never have picked anyway.
    def cooldown_skipped_summary(spec_set)
      return [] if @cooldown_skipped_specs.empty?

      requirements = Hash.new {|h, name| h[name] = [] }
      @requirements.each {|dep| requirements[dep.name] << dep.requirement }
      spec_set.each do |spec|
        spec.dependencies.each {|dep| requirements[dep.name] << dep.requirement }
      end

      resolved_versions = {}
      spec_set.each do |spec|
        version = resolved_versions[spec.name]
        resolved_versions[spec.name] = spec.version if version.nil? || spec.version > version
      end

      newest_skipped = {}
      @cooldown_skipped_specs.each do |(name, version), spec|
        resolved = resolved_versions[name]
        next unless resolved && version > resolved
        next unless requirements[name].all? {|req| req.satisfied_by?(version) }
        newest = newest_skipped[name]
        newest_skipped[name] = spec if newest.nil? || version > newest.version
      end

      newest_skipped.values.sort_by(&:name).map do |spec|
        {
          name: spec.name,
          version: spec.version,
          resolved: resolved_versions[spec.name],
          available_in_days: remaining_cooldown_days(spec),
        }
      end
    end

    def remaining_cooldown_days(spec)
      remaining = (spec.remote.effective_cooldown * 86_400) - (cooldown_now - spec.created_at)
      [(remaining / 86_400.0).ceil, 1].max
    end

    def filter_remote_specs(specs, package)
      if package.prefer_local?
        local_specs = specs.select {|s| s.is_a?(StubSpecification) }

        if local_specs.empty?
          package.consider_remote_versions!
          specs
        else
          local_specs
        end
      else
        specs
      end
    end

    # Ignore versions that depend on themselves incorrectly
    def filter_invalid_self_dependencies(specs, name)
      # Opal: a RemoteSpecification's dependencies come from the (async)
      # quick fetch, so the reject block becomes an index loop here.
      out = []
      i = 0
      while i < specs.length
        s = specs[i]
        i += 1
        next if s.dependencies.__await__.any? {|d| d.name == name && !d.requirement.satisfied_by?(s.version) }
        out << s
      end
      out
    end

    def requirement_satisfied_by?(requirement, spec)
      requirement.satisfied_by?(spec.version) || spec.source.is_a?(Source::Gemspec)
    end

    def repository_for(package)
      source_for(package.name)
    end

    def base_requirements
      @base.base_requirements
    end

    def prepare_dependencies(requirements, packages)
      # Opal: versions_for/select_all_versions read the version memos, which
      # await the source index, so the filter_map block becomes an index loop
      # keeping its next-with-value (filter_map skip) semantics inline.
      out = {}
      entries = to_dependency_hash(requirements, packages).to_a
      i = 0
      while i < entries.length
        dep_package, dep_constraint = entries[i]
        i += 1
        name = dep_package.name

        unless name == "bundler"
          dep_range = dep_constraint.range
          versions = versions_for(dep_package, dep_range)
          if versions.empty?
            if dep_package.ignores_prereleases? || dep_package.prefer_local?
              @all_versions.delete(dep_package)
              @sorted_versions.delete(dep_package)
            end
            dep_package.consider_prereleases! if dep_package.ignores_prereleases?
            dep_package.consider_remote_versions! if dep_package.prefer_local?
            versions = versions_for(dep_package, dep_range)
          end

          if versions.empty? && select_all_versions(dep_package, dep_range).any?
            raise_all_versions_filtered_out!(dep_package)
          end

          unless versions.empty?
            out[dep_package] = dep_constraint
            next
          end

          next unless dep_package.current_platform?

          raise_not_found!(dep_package)
          next
        end

        out[dep_package] = dep_constraint
      end
      out
    end

    def select_all_versions(package, range)
      range.select_versions(all_versions_memo(package))
    end

    def other_specs_matching_message(specs, requirement)
      message = String.new("The source contains the following gems matching '#{requirement}':\n")
      message += specs.map {|s| "  * #{s.full_name}" }.join("\n")
      message
    end

    def requirement_to_range(requirement)
      ranges = requirement.requirements.map do |(op, version)|
        ver = Resolver::Candidate.new(version, priority: -1)
        platform_ver = Resolver::Candidate.new(version, priority: 1)

        case op
        when "~>"
          name = "~> #{ver}"
          bump = Resolver::Candidate.new(version.bump.to_s + ".A")
          Gem::PubGrub::VersionRange.new(name: name, min: ver, max: bump, include_min: true)
        when ">"
          Gem::PubGrub::VersionRange.new(min: platform_ver)
        when ">="
          Gem::PubGrub::VersionRange.new(min: ver, include_min: true)
        when "<"
          Gem::PubGrub::VersionRange.new(max: ver)
        when "<="
          Gem::PubGrub::VersionRange.new(max: platform_ver, include_max: true)
        when "="
          Gem::PubGrub::VersionRange.new(min: ver, max: platform_ver, include_min: true, include_max: true)
        when "!="
          Gem::PubGrub::VersionRange.new(min: ver, max: platform_ver, include_min: true, include_max: true).invert
        else
          raise "bad version specifier: #{op}"
        end
      end

      ranges.inject(&:intersect)
    end

    def to_dependency_hash(dependencies, packages)
      apply_overrides(dependencies).inject({}) do |deps, dep|
        package = packages[dep.name]

        current_req = deps[package]
        new_req = parse_dependency(package, dep.requirement)

        deps[package] = if current_req
          current_req.intersect(new_req)
        else
          new_req
        end

        deps
      end
    end

    def apply_overrides(dependencies)
      return dependencies if @base.overrides.empty?

      dependencies.map do |dep|
        override = Override.find_for(@base.overrides, dep.name, :version)
        next dep unless override
        Gem::Dependency.new(dep.name, override.apply_to(dep.requirement))
      end
    end

    METADATA_DEP_FIELD = {
      "Ruby\0" => :required_ruby_version,
      "RubyGems\0" => :required_rubygems_version,
    }.freeze

    def apply_metadata_overrides(dependencies, name)
      return dependencies if @base.overrides.empty?

      dependencies.map do |dep|
        field = METADATA_DEP_FIELD[dep.name]
        next dep unless field
        override = Override.find_for(@base.overrides, name, field)
        next dep unless override
        Gem::Dependency.new(dep.name, override.apply_to(dep.requirement))
      end
    end

    def bundler_not_found_message(conflict_dependencies)
      candidate_specs = filter_matching_specs(default_bundler_source.specs.search("bundler"), conflict_dependencies)

      if candidate_specs.any?
        target_version = candidate_specs.last.version
        new_command = [File.basename($PROGRAM_NAME), "_#{target_version}_", *ARGV].join(" ")
        "Your bundle requires a different version of Bundler than the one you're running.\n" \
        "Install the necessary version with `gem install bundler:#{target_version}` and rerun bundler using `#{new_command}`\n"
      else
        "Your bundle requires a different version of Bundler than the one you're running, and that version could not be found.\n"
      end
    end
  end
end
