# frozen_string_literal: true
# await: materialize_dependencies, for, complete?, complete_platform, all_platforms, incomplete_specs_for_platform, incomplete_for_platform?, materialize_for_cache, specs, add_extra_platforms!, add_originally_invalid_platforms!, normalize_platforms!, remove_invalid_platforms!

# Opal: upstream vendors tsort here as Gem::TSort; the port uses the stdlib
# tsort library under its own name, as request_set.rb and
# dependency_list.rb already do.
require "tsort"

module Bundler
  class SpecSet
    include Enumerable
    include TSort

    def initialize(specs)
      @specs = specs
    end

    def for(dependencies, platforms = [nil], legacy_platforms = [nil], skips: [])
      if [true, false].include?(platforms)
        Bundler::SharedHelpers.feature_removed! \
          "SpecSet#for received a `check` parameter, but that's no longer used and deprecated. " \
          "SpecSet#for always implicitly performs validation. Please remove this parameter"
      end

      materialize_dependencies(dependencies, platforms, skips: skips)

      # Opal: the Materialization#specs memo awaits the platform match, and a
      # &:specs symbol never joins the async getter's Promise even on a warm
      # memo, so this flat_map is an index loop with an awaited read.
      out = []
      i = 0
      while i < @materializations.length
        out.concat(@materializations[i].specs)
        i += 1
      end
      out.uniq
    end

    def normalize_platforms!(deps, platforms)
      remove_invalid_platforms!(deps, platforms)
      add_extra_platforms!(platforms)

      # Opal: incomplete_for_platform? awaits (it re-runs materialization),
      # so the map! block with its next-with-value becomes an index loop.
      i = 0
      while i < platforms.length
        platform = platforms[i]
        unless platform == Gem::Platform::RUBY
          begin
            Integer(platform.version)
          rescue ArgumentError, TypeError
            i += 1
            next
          end

          less_specific_platform = Gem::Platform.new([platform.cpu, platform.os, nil])
          unless incomplete_for_platform?(deps, less_specific_platform)
            platforms[i] = less_specific_platform
          end
        end
        i += 1
      end

      platforms.uniq!
    end

    def add_originally_invalid_platforms!(platforms, originally_invalid_platforms)
      # Opal: complete_platform awaits the remote index, so the each block
      # becomes an index loop in this async frame.
      entries = originally_invalid_platforms
      i = 0
      while i < entries.length
        platforms << entries[i] if complete_platform(entries[i])
        i += 1
      end
    end

    def remove_invalid_platforms!(deps, platforms, skips: [])
      invalid_platforms = []

      # Opal: incomplete_for_platform? awaits, so the reject! walk becomes an
      # index loop that mutates platforms the same way reject! did.
      i = 0
      while i < platforms.length
        platform = platforms[i]
        if !skips.include?(platform) && incomplete_for_platform?(deps, platform)
          invalid_platforms << platform
          platforms.delete_at(i)
        else
          i += 1
        end
      end

      invalid_platforms
    end

    def add_extra_platforms!(platforms)
      if @specs.empty?
        platforms.concat([Gem::Platform::RUBY]).uniq
        return
      end

      # Opal: all_platforms and complete_platform await, so the select block
      # becomes an index loop in this async frame.
      new_platforms = []
      candidates = all_platforms
      i = 0
      while i < candidates.length
        platform = candidates[i]
        i += 1
        next if platforms.include?(platform)
        next unless Gem::Platform.generic(platform) == Gem::Platform::RUBY

        new_platforms << platform if complete_platform(platform)
      end
      return if new_platforms.empty?

      platforms.concat(new_platforms)
      return if new_platforms.include?(Bundler.local_platform)

      less_specific_platform = new_platforms.find {|platform| platform != Gem::Platform::RUBY && Bundler.local_platform === platform && platform === Bundler.local_platform }
      platforms.delete(Bundler.local_platform) if less_specific_platform
    end

    def validate_deps(s, overrides = s.is_a?(LazySpecification) ? Array(s.overrides) : [])
      # Opal (async pass): a Remote/StubSpecification's dependencies join the
      # async quick fetch, and an each block around that await would be an
      # async arrow Enumerable never joins, so this walk is an index loop in
      # this async frame.
      deps = Override.rewrite_dependencies(overrides, s.name, s.runtime_dependencies.__await__)
      i = 0
      while i < deps.length
        dep = deps[i]
        i += 1
        next if dep.name == "bundler"

        return :missing unless names.include?(dep.name)

        override = Override.find_for(overrides, dep.name, :version)
        dep = Gem::Dependency.new(dep.name, override.apply_to(dep.requirement)) if override
        return :invalid if none? {|spec| dep.matches_spec?(spec) }
      end

      :valid
    end

    def [](key)
      key = key.name if key.respond_to?(:name)
      lookup[key]&.reverse || []
    end

    def []=(key, value)
      delete_by_name(key)

      add_spec(value)
    end

    def delete(specs)
      Array(specs).each {|spec| remove_spec(spec) }
    end

    def sort!
      self
    end

    def to_a
      sorted.dup
    end

    def to_hash
      lookup.dup
    end

    def materialize(deps)
      materialize_dependencies(deps)

      SpecSet.new(materialized_specs)
    end

    # Materialize for all the specs in the spec set, regardless of what platform they're for
    # @return [Array<Gem::Specification>]
    def materialized_for_all_platforms
      # Opal: materialize_for_cache awaits the remote index, so the map
      # block becomes an index loop in this async frame.
      out = []
      i = 0
      while i < @specs.length
        s = @specs[i]
        i += 1
        unless s.is_a?(LazySpecification)
          out << s
          next
        end
        spec = s.materialize_for_cache
        raise GemNotFound, "Could not find #{s.full_name} in any of the sources" unless spec
        out << spec
      end
      out
    end

    def incomplete_for_platform?(deps, platform)
      incomplete_specs_for_platform(deps, platform).any?
    end

    def incomplete_specs_for_platform(deps, platform)
      return [] if @specs.empty?

      validation_set = self.class.new(@specs)
      validation_set.for(deps, [platform])
      validation_set.incomplete_specs
    end

    def missing_specs_for(deps)
      materialize_dependencies(deps)

      missing_specs
    end

    def missing_specs
      @materializations.flat_map(&:completely_missing_specs)
    end

    def partially_missing_specs
      @materializations.flat_map(&:partially_missing_specs)
    end

    def incomplete_specs
      @materializations.flat_map(&:incomplete_specs)
    end

    def insecurely_materialized_specs
      materialized_specs.select(&:insecurely_materialized?)
    end

    def -(other)
      SharedHelpers.feature_removed! "SpecSet#- has been removed with no replacement"
    end

    def find_by_name_and_platform(name, platform)
      lookup[name]&.detect {|spec| spec.installable_on_platform?(platform) }
    end

    def specs_with_additional_variants_from(other)
      # Opal: additional_variants_from joins the async dependency validation;
      # its Promise is joined here.
      sorted | additional_variants_from(other).__await__
    end

    def delete_by_name(name)
      @specs.reject! {|spec| spec.name == name }
      @sorted&.reject! {|spec| spec.name == name }
      return if @lookup.nil?

      @lookup[name] = nil
    end

    def version_for(name)
      exemplary_spec(name)&.version
    end

    def what_required(spec)
      # Opal (async pass): the deps read can join the async quick fetch, and a
      # find block around it would be an async arrow Enumerable never joins, so
      # this walk is an index loop with find's first-truthy semantics.
      entries = to_a
      req = nil
      i = 0
      while i < entries.length
        s = entries[i]
        i += 1
        if s.runtime_dependencies.__await__.any? {|d| d.name == spec.name }
          req = s
          break
        end
      end
      unless req
        return [spec]
      end
      # Opal (async pass): this method is async (the deps read above joins),
      # so the recursive call answers a Promise too - __await__ joins it here
      # before the append.
      what_required(req).__await__ << spec
    end

    def <<(spec)
      SharedHelpers.feature_removed! "SpecSet#<< has been removed with no replacement"
    end

    def length
      @specs.length
    end

    def size
      @specs.size
    end

    def empty?
      @specs.empty?
    end

    def each(&b)
      sorted.each(&b)
    end

    def names
      lookup.keys
    end

    def valid?(s)
      s.matches_current_metadata? && valid_dependencies?(s)
    end

    def to_s
      map(&:full_name).to_s
    end

    private

    def materialize_dependencies(dependencies, platforms = [nil], skips: [])
      handled = ["bundler"].product(platforms).map {|k| [k, true] }.to_h
      deps = dependencies.product(platforms)
      @materializations = []

      # Opal (async pass): complete? awaits the platform match (the remote
      # index), and Kernel#loop would drop an async block's Promise, so this
      # drain is a real while loop in this async frame.
      dep = nil
      while (dep = deps.shift)

        dependency = dep[0]
        platform = dep[1]
        name = dependency.name

        key = [name, platform]
        next if handled.key?(key)

        handled[key] = true

        materialization = Materialization.new(dependency, platform, candidates: lookup[name])

        deps.concat(materialization.dependencies.__await__) if materialization.complete?

        @materializations << materialization unless skips.include?(name)
      end

      @materializations
    end

    def materialized_specs
      @materializations.filter_map(&:materialized_spec)
    end

    def complete_platform(platform)
      new_specs = []

      # Opal: the source.specs read awaits the remote index, so the all?
      # walk (with its short-circuit) becomes an index loop in this frame.
      valid_platform = true
      entries = lookup.to_a
      i = 0
      while i < entries.length
        specs = entries[i][1]
        i += 1
        spec = specs.first
        # The matching candidates returned by source.specs.search are remote
        # specs that do not carry the override list themselves. Borrow it from
        # the LazySpec we are validating so platform-variant validation honors
        # the same overrides the install/resolve path already applies.
        overrides = spec.is_a?(LazySpecification) ? Array(spec.overrides) : []
        matching_specs = spec.source.specs.search([spec.name, spec.version])
        # Opal: validate_deps joins the async quick fetch (runtime
        # dependencies), and a find block around it would be an async arrow
        # Enumerable never joins, so this is an index loop keeping find's
        # first-truthy semantics.
        platform_spec = nil
        platform_candidates = MatchPlatform.select_best_platform_match(matching_specs, platform)
        k = 0
        while k < platform_candidates.length
          s = platform_candidates[k]
          k += 1
          if s.matches_current_metadata_with_overrides?(overrides) && validate_deps(s, overrides).__await__ == :valid
            platform_spec = s
            break
          end
        end

        if platform_spec
          unless specs.include?(platform_spec)
            new_lazy = LazySpecification.from_spec(platform_spec).__await__
            # Carry the overrides forward so a follow-up complete_platform
            # call that picks this synthesized variant as its exemplar still
            # honors the user's override list.
            new_lazy.overrides = overrides if overrides.any?
            new_specs << new_lazy
          end
        else
          valid_platform = false
          break
        end
      end

      if valid_platform && new_specs.any?
        new_specs.each {|spec| add_spec(spec) }
      end

      valid_platform
    end

    def all_platforms
      # Opal: the source.specs read awaits, so the flat_map becomes an index
      # loop in this async frame.
      out = []
      i = 0
      while i < @specs.length
        spec = @specs[i]
        i += 1
        out.concat(spec.source.specs.search([spec.name, spec.version]).map(&:platform))
      end
      out.uniq
    end

    def additional_variants_from(other)
      # Opal (async pass): valid_dependencies? joins the async quick fetch
      # (validate_deps), and a select block around it would be an async arrow
      # Enumerable never joins, so this walk is an index loop keeping the
      # select semantics (and the source back-assignment).
      out = []
      entries = other.to_a
      i = 0
      while i < entries.length
        other_spec = entries[i]
        i += 1
        spec = exemplary_spec(other_spec.name)
        next unless spec

        selected = spec.version == other_spec.version && valid_dependencies?(other_spec).__await__
        other_spec.source = spec.source if selected
        out << other_spec if selected
      end
      out
    end

    def valid_dependencies?(s)
      validate_deps(s).__await__ == :valid
    end

    def sorted
      @sorted ||= ([lookup["rake"]&.first] + tsort).compact.uniq
    rescue TSort::Cyclic => error
      cgems = extract_circular_gems(error)
      raise CyclicDependencyError, "Your bundle requires gems that depend" \
        " on each other, creating an infinite loop. Please remove either" \
        " gem '#{cgems[0]}' or gem '#{cgems[1]}' and try again."
    end

    def extract_circular_gems(error)
      error.message.scan(/@name="(.*?)"/).flatten
    end

    def lookup
      @lookup ||= begin
        lookup = {}
        @specs.each do |s|
          index_spec(lookup, s.name, s)
        end
        lookup
      end
    end

    def tsort_each_node
      # MUST sort by name for backwards compatibility
      @specs.sort_by(&:name).each {|s| yield s }
    end

    def tsort_each_child(s)
      dependencies = s.is_a?(LazySpecification) ? Override.rewrite_dependencies(s.overrides, s.name, s.dependencies) : s.dependencies
      dependencies.sort_by(&:name).each do |d|
        next if d.type == :development

        specs_for_name = lookup[d.name]
        next unless specs_for_name

        specs_for_name.each {|s2| yield s2 }
      end
    end

    def add_spec(spec)
      @specs << spec

      name = spec.name

      @sorted&.insert(@sorted.bsearch_index {|s| s.name >= name } || @sorted.size, spec)
      return if @lookup.nil?

      index_spec(@lookup, name, spec)
    end

    def remove_spec(spec)
      @specs.delete(spec)
      @sorted&.delete(spec)
      return if @lookup.nil?

      indexed_specs = @lookup[spec.name]
      return unless indexed_specs

      if indexed_specs.size > 1
        @lookup[spec.name].delete(spec)
      else
        @lookup[spec.name] = nil
      end
    end

    def index_spec(hash, key, value)
      hash[key] ||= []
      hash[key] << value
    end

    def exemplary_spec(name)
      self[name].first
    end
  end
end
