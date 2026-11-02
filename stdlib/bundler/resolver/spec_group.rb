# frozen_string_literal: true
# await: __await__

module Bundler
  class Resolver
    class SpecGroup
      attr_reader :specs

      def initialize(specs)
        @specs = specs
      end

      def empty?
        @specs.empty?
      end

      def name
        @name ||= exemplary_spec.name
      end

      def version
        @version ||= exemplary_spec.version
      end

      def source
        @source ||= exemplary_spec.source
      end

      def to_specs(force_ruby_platform, most_specific_locked_platform)
        # Opal (async pass): LazySpecification.from_spec reads the specs'
        # dependencies, which join the async quick fetch for remote/stub
        # candidates; a map block around that await would be an async arrow
        # map never joins, so this walk is an index loop in this async frame.
        out = []
        i = 0
        while i < @specs.length
          lazy_spec = LazySpecification.from_spec(@specs[i]).__await__
          lazy_spec.force_ruby_platform = force_ruby_platform
          lazy_spec.most_specific_locked_platform = most_specific_locked_platform
          out << lazy_spec
          i += 1
        end
        out
      end

      def to_s
        sorted_spec_names.join(", ")
      end

      # Opal: the deps of a RemoteSpecification arrive over the quick fetch
      # (async), so the flat_map block becomes an index loop and the memo
      # keeps a real Array, not a Promise.
      def dependencies
        return @dependencies if @dependencies
        out = []
        i = 0
        while i < @specs.length
          out.concat(@specs[i].expanded_dependencies.__await__)
          i += 1
        end
        @dependencies = out.uniq.sort
      end

      def ==(other)
        sorted_spec_names == other.sorted_spec_names
      end

      def merge(other)
        # Opal (async pass): equivalent? joins the async dependencies read,
        # so its answer is a Promise - the guard would see it as truthy even
        # for a non-equivalent group. __await__ unwraps it in this frame
        # (making merge async); resolver.rb's all_specs_for joins the call.
        return false unless equivalent?(other).__await__

        @specs |= other.specs

        true
      end

      protected

      def sorted_spec_names
        @specs.map(&:full_name).sort
      end

      private

      def equivalent?(other)
        name == other.name && version == other.version && source == other.source && dependencies.__await__ == other.dependencies.__await__
      end

      def exemplary_spec
        @specs.first
      end
    end
  end
end
