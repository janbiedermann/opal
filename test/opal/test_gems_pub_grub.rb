# frozen_string_literal: true
# await: *await*

# The PubGrub solver RubyGems vendors, ported 1:1 into
# rubygems/vendored_pub_grub: it is what makes resolution on Opal the same
# resolution RubyGems does (GEMS.md, §1). Nothing here needs the filesystem or
# the network; the async pass-through the RubyGems bridge adds is that
# VersionSolver#solve answers a Promise, so every solve below is awaited - the
# package blocks are synchronous registrations.

require "test/unit"
require "await"
require "rubygems"
require "rubygems/vendored_pub_grub"

class TestGemsPubGrub < Test::Unit::TestCase
  # the block registers the packages, the solve returns a Promise of the
  # solution; callers end the call with .await
  def pubgrub_solve(&block)
    source = Gem::PubGrub::StaticPackageSource.new(&block)
    Gem::PubGrub::VersionSolver.new(source: source).solve
  end

  def test_solves_the_requirements_the_root_asks_for
    solution = pubgrub_solve { |s|
      s.add "a", "1.0.0", deps: { "b" => "~> 2.0" }
      s.add "b", "2.0.0"
      s.add "b", "1.0.0"
      s.add "c", "1.0.0", deps: { "b" => ">= 2.0" }
      s.root deps: { "a" => ">= 0", "c" => ">= 0" }
    }.await

    assert_equal "1.0.0", solution["a"].to_s
    assert_equal "2.0.0", solution["b"].to_s
    assert_equal "1.0.0", solution["c"].to_s
  end

  def test_backs_up_to_an_older_version_when_the_one_it_chose_conflicts
    solution = pubgrub_solve { |s|
      s.add "a", "1.0.0", deps: { "b" => "< 2.0" }
      s.add "b", "3.0.0"
      s.add "b", "2.0.0"
      s.add "b", "1.0.0"
      s.root deps: { "a" => ">= 0", "b" => ">= 0" }
    }.await

    # b is tried at its newest first, and a is what sends it down to 1.0.0
    assert_equal "1.0.0", solution["b"].to_s
  end

  def test_fails_with_a_message_that_says_which_requirement_could_not_be_met
    error = nil
    begin
      pubgrub_solve { |s|
        s.add "a", "1.0.0", deps: { "b" => "> 5" }
        s.add "b", "1.0.0"
        s.root deps: { "a" => ">= 0" }
      }.await
    rescue Gem::PubGrub::SolveFailure => e
      error = e
    end

    refute_nil error
    assert_includes error.message, "Could not find compatible versions"
    assert_includes error.message, "no versions satisfy b > 5"
    assert_includes error.message, "version solving has failed"
  end

  # The bridge the resolver hands its requirements through: Gem::Requirement's
  # operators become PubGrub ranges, whose own syntax is the one that shows up
  # in the failure messages above.
  def test_reads_a_gem_requirement_as_a_version_range
    range = Gem::PubGrub::RubyGems.requirement_to_range(Gem::Requirement.new("~> 2.0"))

    assert_equal true, range.include?(Gem::Version.new("2.0.0"))
    assert_equal true, range.include?(Gem::Version.new("2.9.9"))
    assert_equal false, range.include?(Gem::Version.new("3.0.0"))
    assert_equal false, range.include?(Gem::Version.new("1.9.9"))

    assert_equal false, Gem::PubGrub::RubyGems.requirement_to_range(Gem::Requirement.new("!= 2.0.0"))
      .include?(Gem::Version.new("2.0.0"))
  end

  def test_meets_a_dependency_that_names_a_version_an_operator_and_nothing_else
    source = Gem::PubGrub::StaticPackageSource.new { |s|
      s.add "a", "1.0.0"
      s.add "a", "0.1.0"
      s.root deps: { "a" => ">= 0.5" }
    }

    constraint = source.parse_dependency("a", ">= 0.5")
    assert_equal "a >= 0.5", constraint.to_s
    assert_equal true, constraint.range.include?(Gem::Version.new("1.0.0"))
    assert_equal false, constraint.range.include?(Gem::Version.new("0.1.0"))

    # a package the source does not know is not a constraint at all
    assert_equal false, source.parse_dependency("nope", ">= 0")
  end
end
