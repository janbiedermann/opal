# frozen_string_literal: true
# await: specs, unmet_deps, double_check_for, dependency_names_to_double_check

module Bundler
  class Source
    class RubygemsAggregate
      attr_reader :source_map, :sources

      def initialize(sources, source_map, excluded_sources = [])
        @sources = sources
        @source_map = source_map
        @excluded_sources = excluded_sources

        # Opal (async pass): build_index reads each member source's specs,
        # which join the async remote index, and a constructor cannot join a
        # Promise - so the build defers to the first specs read.
        @index = nil
      end

      def specs
        @index ||= build_index
      end

      def identifier
        to_s
      end

      def to_s
        "any of the sources"
      end

      private

      def build_index
        # Opal (async pass): source.specs and source.unmet_deps join the async
        # remote index, and Index.build's tap-style block would drop the async
        # block's join, so this builds the index in this frame with index loops.
        idx = Index.new

        dependency_names = source_map.pinned_spec_names | source_map.replacement_names

        all = sources.all_sources
        i = 0
        while i < all.length
          source = all[i]
          i += 1
          next if @excluded_sources.include?(source)

          source.dependency_names = dependency_names - source_map.pinned_spec_names(source)
          idx.add_source source.specs
          dependency_names.concat(source.unmet_deps).uniq!
        end

        double_check_for_index(idx, dependency_names)
        idx
      end

      # Suppose the gem Foo depends on the gem Bar.  Foo exists in Source A.  Bar has some versions that exist in both
      # sources A and B.  At this point, the API request will have found all the versions of Bar in source A,
      # but will not have found any versions of Bar from source B, which is a problem if the requested version
      # of Foo specifically depends on a version of Bar that is only found in source B. This ensures that for
      # each spec we found, we add all possible versions from all sources to the index.
      def double_check_for_index(idx, dependency_names)
        pinned_names = source_map.pinned_spec_names

        names = :names # do this so we only have to traverse to get dependency_names from the index once
        unmet_dependency_names = lambda do
          return names unless names == :names
          # Opal (async pass): dependency_names_to_double_check joins the async
          # quick fetch - the poisoned name awaits each read at frame level of
          # this lambda - and the lambda's Promise is joined by
          # double_check_for's .call.__await__ on the other side.
          new_names = []
          all = sources.all_sources
          i = 0
          while i < all.length
            new_names << all[i].dependency_names_to_double_check
            i += 1
          end
          return names = nil if new_names.compact!
          names = new_names.flatten(1).concat(dependency_names)
          names.uniq!
          names -= pinned_names
          names
        end

        all = sources.all_sources
        i = 0
        while i < all.length
          all[i].double_check_for(unmet_dependency_names)
          i += 1
        end
      end
    end
  end
end
