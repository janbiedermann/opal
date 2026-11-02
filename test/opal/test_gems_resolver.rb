# frozen_string_literal: true
# await: *await*

# Gem::Resolver (the successor of spec/opal/gems/resolver_spec.rb), the layer
# that turns a dependency tree into the list of gems to activate or install,
# on top of the PubGrub solver RubyGems vendors. The sets here are the ones
# these tests reach without a server: the .gem files of a directory
# (Gem::Source::Local) and the gems already installed (Gem::Source::Installed).
# The sets that read an index over HTTP live in test_gems_remote_source.rb.
#
# Note on shape: the awaits cannot sit inside an each/map block or the block
# form of Dir.chdir - a block that awaits is an async arrow those sync
# iterators never join - so the walks are index loops and the directory
# change is a plain Dir.chdir around them.

require "test/unit"
require "await"
require "fileutils"
require "rubygems"
require "rubygems/resolver"

class TestGemsResolver < Test::Unit::TestCase
  def build_gem(name, version, deps: {})
    src = File.join @repo, "src-#{name}-#{version}"
    FileUtils.mkdir_p File.join(src, "lib")
    File.write File.join(src, "lib/#{name}.rb"), "module #{name.capitalize}\nend\n"

    spec = Gem::Specification.new(name, version)
    spec.summary       = "the #{name} gem"
    spec.authors       = ["Opal"]
    spec.files         = ["lib/#{name}.rb"]
    spec.require_paths = ["lib"]
    deps.each {|dep, req| spec.add_runtime_dependency dep, req }

    Dir.chdir src do
      FileUtils.mv File.join(src, Gem::Package.build(spec)),
                   File.join(@repo, "#{name}-#{version}.gem")
    end
  end

  def setup
    # absolute (the builders chdir before moving the built .gem)
    @dir  = File.expand_path File.join("tmp", "gem_resolver-#{Process.pid}")
    @repo = File.join @dir, "repo"
    FileUtils.mkdir_p @repo

    build_gem "tiny", "0.1.0"
    build_gem "tiny", "0.2.0"
    build_gem "helper", "1.0.0", deps: { "tiny" => "~> 0.1" }
    # a gem whose own dependency is out of reach in this repository
    build_gem "farseeker", "1.0.0", deps: { "tiny" => "> 0.2.0" }

    @paths = Gem.paths
    Gem.paths = Gem::PathSupport.new(
      "GEM_HOME" => File.join(@dir, "home"), "GEM_PATH" => File.join(@dir, "home"),
      "GEM_SPEC_CACHE" => File.join(@dir, "specs")
    )
    Gem::Specification.reset
  end

  def teardown
    Gem.loaded_specs.clear
    Gem.paths = @paths
    Gem::Specification.reset
    FileUtils.rm_rf @dir
  end

  # the awaits cannot live in a Dir.chdir block form: the block form returns
  # without joining an async block, and cwd goes back too early. This helper
  # awaits the block itself, so the block keeps the repository as its cwd for
  # the whole awaited body; callers end the call with .await.
  def in_repo(&block)
    saved = Dir.pwd
    Dir.chdir @repo
    begin
      block.call.await
    ensure
      Dir.chdir saved
    end
  end

  def test_finds_a_gem_of_the_local_repository_as_a_specification_of_that_source
    in_repo {
      set = Gem::Resolver::InstallerSet.new :local
      request = Gem::Resolver::DependencyRequest.new Gem::Dependency.new("helper", ">= 0"), nil

      found = set.find_all(request).await

      fulls = []
      i = 0
      while i < found.length
        fulls << found[i].spec.await.full_name
        i += 1
      end
      assert_equal ["helper-1.0.0"], fulls
      assert_equal Gem::Resolver::IndexSpecification, found.first.class
      assert_equal Gem::Source::Local, found.first.source.class

      # only a LocalSpecification - a .gem named on the command line rather than
      # found through a source - answers true here
      assert_equal false, found.first.local?
    }.await
  end

  def test_resolves_the_dependencies_of_a_local_gem_into_activation_requests
    requests = in_repo {
      set = Gem::Resolver::InstallerSet.new :local
      Gem::Resolver.new([Gem::Dependency.new("helper", ">= 0")], set).resolve
    }.await

    names = []
    i = 0
    while i < requests.length
      names << requests[i].spec.full_name
      i += 1
    end
    assert_equal ["helper-1.0.0", "tiny-0.2.0"], names.sort

    # the newest tiny the requirement allows is 0.2.0, and nothing is installed
    assert_equal [false, false], requests.map {|r| r.installed? }
  end

  def test_says_which_dependency_nothing_here_can_satisfy
    error = nil
    begin
      in_repo {
        set = Gem::Resolver::InstallerSet.new :local
        Gem::Resolver.new([Gem::Dependency.new("nope", ">= 0")], set).resolve.await
      }.await
    rescue Gem::UnsatisfiableDependencyError => e
      error = e
    end

    refute_nil error
    assert_equal "nope", error.dependency.dependency.name
    assert_includes error.message, "user requested 'nope"
  end

  def test_fails_the_solve_when_the_tree_a_gem_broughts_in_cannot_be_satisfied
    error = nil
    begin
      in_repo {
        set = Gem::Resolver::InstallerSet.new :local
        Gem::Resolver.new([Gem::Dependency.new("farseeker", ">= 0")], set).resolve.await
      }.await
    rescue Gem::DependencyResolutionError => e
      error = e
    end

    refute_nil error
    assert_includes error.explanation, "every version of farseeker depends on tiny > 0.2.0"
    assert_includes error.explanation, "no versions satisfy tiny > 0.2.0"
    assert_equal error.explanation, error.message
  end

  def test_installs_what_the_resolution_asks_for_dependencies_first
    in_repo {
      set = Gem::Resolver::InstallerSet.new :local
      requests = Gem::Resolver.new([Gem::Dependency.new("helper", ">= 0")], set).resolve.await

      # the installer refuses a gem whose own dependencies are not in place yet,
      # so a resolved set has to go in dependency order and not in resolution
      # order - what Gem::RequestSet#sorted_requests does for the install driver
      specs = []
      i = 0
      while i < requests.length
        specs << requests[i].spec.spec.await
        i += 1
      end
      list = Gem::DependencyList.new
      list.add(*specs)
      order = list.dependency_order.reverse
      assert_equal ["tiny-0.2.0", "helper-1.0.0"], order.map(&:full_name)

      by_name = requests.to_h {|request| [request.full_name, request] }
      j = 0
      while j < order.length
        spec = order[j]
        j += 1
        gem = by_name[spec.full_name].download(File.join(@dir, "download")).await
        Gem::Installer.at(gem, install_dir: Gem.dir).install
      end
    }.await
    Gem::Specification.reset

    assert_equal ["0.2.0"], Gem::Specification.find_all_by_name("tiny").map {|s| s.version.to_s }
    assert_equal ["tiny"], Gem::Specification.find_by_name("helper").runtime_dependencies.map(&:name)
    assert File.exist?(File.join(Gem.dir, "gems", "helper-1.0.0", "lib", "helper.rb"))
  end

  def test_resolves_against_the_gems_that_are_already_installed
    in_repo {
      Gem::Installer.at("tiny-0.1.0.gem", install_dir: Gem.dir).install
    }.await
    Gem::Specification.reset

    requests = Gem::Resolver.for_current_gems([Gem::Dependency.new("tiny", "~> 0.1")]).resolve.await

    names = []
    i = 0
    while i < requests.length
      names << requests[i].spec.full_name
      i += 1
    end
    assert_equal ["tiny-0.1.0"], names
    assert_equal [true], requests.map {|r| r.installed? }
  end

  def test_says_a_root_dependency_is_unsatisfiable_when_no_source_offers_it
    # The seam of M4 is gone: a remote domain now really does ask its sources,
    # and with none configured the solve fails on the dependency itself rather
    # than on a missing transport.
    saved = Gem.sources.to_a
    error = nil
    begin
      Gem.sources = []
      in_repo {
        set = Gem::Resolver::InstallerSet.new :remote
        set.add_always_install(Gem::Dependency.new("helper", ">= 0")).await
      }.await
    rescue Gem::Exception => e
      error = e
    ensure
      Gem.sources = saved
    end

    refute_nil error
    assert_equal Gem::UnsatisfiableDependencyError, error.class
    assert_includes error.message, "user requested 'helper (>= 0)'"
  end
end
