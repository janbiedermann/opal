# frozen_string_literal: true
# await: versions_for, all_versions_for, next_term_to_try_from, most_preferred_version_of, priority_key_for, version_indexes_for

# Custom PubGrub strategy with caching for version selection.
# Modeled after Bundler's
# strategy to avoid redundant versions_for calls during the solver's
# package selection loop.
#
# Opal: all_versions_for and versions_for on the source await the network.
# The default-proc memo upstream keeps for @version_indexes would run
# inside Hash#[] and cannot await, so it becomes the version_indexes_for
# method below; and next_term_to_try_from's min_by block would compile to
# an async arrow Enumerable never joins, so the minimum is picked in an
# index loop (keeping min_by's first-of-equals behaviour). The @package_
# priority_cache stays a default proc: it is a plain bucket of hashes with
# no computation behind it, and its fill happens in priority_key_for's own
# frame.

class Gem::Resolver::Strategy
  def initialize(source)
    @source = source
    @package_priority_cache = Hash.new {|h, pkg| h[pkg] = {} }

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
      if Gem::PubGrub::Package.root?(package)
        { Gem::PubGrub::Package.root_version => 0 }
      else
        @source.all_versions_for(package).each.with_index.to_h
      end
  end

  def next_term_to_try_from(unsatisfied)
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
    @package_priority_cache[package][range] ||= begin
      matching_versions = @source.versions_for(package, range)
      higher_versions = @source.versions_for(package, range.upper_invert)

      [matching_versions.count <= 1 ? 0 : 1, higher_versions.count]
    end
  end
end
