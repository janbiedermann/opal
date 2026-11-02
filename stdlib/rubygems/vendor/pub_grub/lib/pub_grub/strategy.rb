# await: versions_for, all_versions_for, next_term_to_try_from, most_preferred_version_of, priority_key_for, version_indexes_for

module Gem::PubGrub
  class Strategy
    def initialize(source)
      @source = source

      @root_package = Package.root
      @root_version = Package.root_version

      # Opal: all_versions_for awaits the network. The default-proc memo
      # upstream keeps here would run inside Hash#[] and could not await,
      # so the memo is the method below over a plain hash.
      @version_indexes = {}
    end

    def next_package_and_version(unsatisfied)
      package, range = next_term_to_try_from(unsatisfied)

      [package, most_preferred_version_of(package, range)]
    end

    private

    def most_preferred_version_of(package, range)
      versions = @source.versions_for(package, range)

      indexes = version_indexes_for(package)
      versions.min_by {|version| indexes[version] || Float::INFINITY }
    end

    def version_indexes_for(package)
      @version_indexes[package] ||=
        if package == @root_package
          { @root_version => 0 }
        else
          @source.all_versions_for(package).each.with_index.to_h
        end
    end

    def next_term_to_try_from(unsatisfied)
      # Opal: versions_for awaits, and a min_by block around it would be an
      # async arrow Enumerable never joins, so this walks the pairs and keeps
      # min_by's first-of-equals behaviour.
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
      matching_versions = @source.versions_for(package, range)
      higher_versions = @source.versions_for(package, range.upper_invert)

      [matching_versions.count <= 1 ? 0 : 1, higher_versions.count]
    end
  end
end
