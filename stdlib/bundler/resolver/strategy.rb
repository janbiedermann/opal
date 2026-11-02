# frozen_string_literal: true
# await: next_package_and_version, next_term_to_try_from, most_preferred_version_of, priority_key_for, versions_for, sort_versions_by_preferred

module Bundler
  class Resolver
    class Strategy
      def initialize(source)
        @source = source
        # Opal (async pass): versions_for awaits the remote index, and the
        # default-proc memo upstream kept here would run inside Hash#[],
        # where no await can sit; the memo becomes the priority_key_for
        # method below over a plain hash.
        @package_priority_cache = {}
      end

      def next_package_and_version(unsatisfied)
        package, range = next_term_to_try_from(unsatisfied)

        [package, most_preferred_version_of(package, range).first]
      end

      private

      def next_term_to_try_from(unsatisfied)
        # Opal: the priority key awaits, and a min_by block around it would
        # be an async arrow Enumerable never joins, so this walks the pairs
        # and keeps min_by's first-of-equals behaviour.
        entries = unsatisfied.to_a
        best = nil
        best_key = nil
        i = 0
        while i < entries.length
          package, range = entries[i]
          key = priority_key_for(package, range)
          if best_key.nil? || (key <=> best_key) < 0
            best = [package, range]
            best_key = key
          end
          i += 1
        end
        best
      end

      def priority_key_for(package, range)
        cached = @package_priority_cache[[package, range]]
        return cached if cached

        matching_versions = @source.versions_for(package, range)
        higher_versions = @source.versions_for(package, range.upper_invert)

        @package_priority_cache[[package, range]] = [matching_versions.count <= 1 ? 0 : 1, higher_versions.count]
      end

      def most_preferred_version_of(package, range)
        versions = @source.versions_for(package, range)

        # Conditional avoids (among other things) calling
        # sort_versions_by_preferred with the root package
        if versions.size > 1
          @source.sort_versions_by_preferred(package, versions)
        else
          versions
        end
      end
    end
  end
end
