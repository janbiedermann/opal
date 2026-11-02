# frozen_string_literal: true
# await: all_requirements

module Bundler
  class SourceMap
    attr_reader :sources, :dependencies, :locked_specs, :replacement_names

    def initialize(sources, dependencies, locked_specs, replacement_names = [])
      @sources = sources
      @dependencies = dependencies
      @locked_specs = locked_specs
      # No gemspec names a gem that a `from:`/`to:` override substitutes, so
      # the dependency API never fetches it unless asked.
      @replacement_names = replacement_names
    end

    def pinned_spec_names(skip = nil)
      direct_requirements.reject {|_, source| source == skip }.keys
    end

    def all_requirements(excluded_sources = [])
      requirements = direct_requirements.dup

      explicit_sources = sources.non_default_explicit_sources.reject do |source|
        excluded_sources.include?(source)
      end

      unmet_deps = []
      # Opal (async pass): a source's spec_names/unmet_deps join its async
      # specs memo, and a map block around that await would be an async
      # arrow Kernel#map drops, so this walk is an index loop.
      i = 0
      while i < explicit_sources.length
        source = explicit_sources[i]
        i += 1
        source.add_dependency_names(replacement_names)
        names = source.spec_names.__await__ - pinned_spec_names
        j = 0
        while j < names.length
          indirect_dependency_name = names[j]
          j += 1
          previous_source = requirements[indirect_dependency_name]
          if previous_source.nil?
            requirements[indirect_dependency_name] = source
          else
            msg = ["The gem '#{indirect_dependency_name}' was found in multiple relevant sources."]
            msg.concat [previous_source, source].map {|s| "  * #{s}" }.sort
            msg << "You must add this gem to the source block for the source you wish it to be installed from."
            msg = msg.join("\n")

            raise SecurityError, msg
          end
        end

        unmet_deps << source.unmet_deps.__await__
      end

      sources.default_source.add_dependency_names(unmet_deps.flatten + replacement_names - requirements.keys)

      requirements
    end

    def direct_requirements
      @direct_requirements ||= begin
        requirements = {}
        default = sources.default_source
        dependencies.each do |dep|
          dep_source = dep.source || default
          dep_source.add_dependency_names(dep.name)
          requirements[dep.name] = dep_source
        end
        requirements
      end
    end

    def locked_requirements
      @locked_requirements ||= begin
        requirements = {}
        locked_specs.each do |locked_spec|
          source = locked_spec.source
          source.add_dependency_names(locked_spec.name)
          requirements[locked_spec.name] = source
        end
        requirements
      end
    end
  end
end
