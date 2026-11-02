# frozen_string_literal: true
# await: *await*

# The driver that turns "install this gem" into a resolution, a download and a
# set of installs in the right order: Gem::DependencyInstaller, which builds a
# Gem::RequestSet over a Gem::Resolver::InstallerSet (the successor of
# spec/opal/gems/dependency_installer_spec.rb). Everything here runs against a
# directory of .gem files - the domain is :local.
#
# Note on shape: the awaits cannot sit inside the block form of Dir.chdir - a
# block that awaits is an async arrow the block form never joins - so the tests
# go through in_repo, which awaits the block it is given.

require "test/unit"
require "await"
require "fileutils"
require "rubygems"

class TestGemsDependencyInstaller < Test::Unit::TestCase
  def build_local_gem(dir, name, version, deps: {})
    src = File.join dir, "src-#{name}-#{version}"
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
                   File.join(dir, "#{name}-#{version}.gem")
    end
  end

  def isolate_gem_home(dir)
    Gem.paths = Gem::PathSupport.new(
      "GEM_HOME" => File.join(dir, "home"), "GEM_PATH" => File.join(dir, "home"),
      "GEM_SPEC_CACHE" => File.join(dir, "specs")
    )
    Gem::Specification.reset
  end

  def setup
    # absolute (the builders chdir before moving the built .gem)
    @dir  = File.expand_path File.join("tmp", "gem_dependency_installer-#{Process.pid}")
    @repo = File.join @dir, "repo"
    @home = File.join @dir, "home"
    FileUtils.mkdir_p @repo

    build_local_gem @repo, "tiny", "0.1.0"
    build_local_gem @repo, "tiny", "0.2.0"
    build_local_gem @repo, "helper", "1.0.0", deps: { "tiny" => "~> 0.1" }

    @paths = Gem.paths
    isolate_gem_home @dir
  end

  def teardown
    Gem.loaded_specs.clear
    Gem.paths = @paths
    Gem::Specification.reset
    FileUtils.rm_rf @dir
  end

  # the awaits cannot live in a Dir.chdir block form: the block form returns
  # without joining an async block, and cwd goes back too early. This helper
  # awaits the block it is given, so the block keeps the repository as its cwd
  # for the whole awaited body; callers end the call with .await.
  def in_repo(&block)
    saved = Dir.pwd
    Dir.chdir @repo
    begin
      block.call.__await__
    ensure
      Dir.chdir saved
    end
  end

  def installer(**options)
    Gem::DependencyInstaller.new(**{ domain: :local, install_dir: @home }.merge(options))
  end

  def test_installs_a_gem_of_the_local_repository_together_with_what_it_needs
    installed = in_repo { installer.install("helper") }.await

    assert_equal ["helper-1.0.0", "tiny-0.2.0"], installed.map(&:full_name)

    Gem::Specification.reset
    assert_equal ["helper-1.0.0", "tiny-0.2.0"],
      Gem::Specification.to_a.map(&:full_name).sort

    # the newest tiny the requirement allows, and nothing of the older one
    assert_equal true, File.exist?(File.join(@home, "gems", "tiny-0.2.0"))
    assert_equal false, File.exist?(File.join(@home, "gems", "tiny-0.1.0"))
  end

  def test_installs_the_gem_named_on_the_command_line_dependencies_included
    installed = in_repo { installer.install("./helper-1.0.0.gem") }.await

    assert_equal ["helper-1.0.0", "tiny-0.2.0"], installed.map(&:full_name)
  end

  def test_installs_only_the_named_gem_when_its_dependencies_are_ignored
    installed = in_repo do
      installer(ignore_dependencies: true).install("helper")
    end.await

    assert_equal ["helper-1.0.0"], installed.map(&:full_name)

    Gem::Specification.reset
    assert_equal ["helper-1.0.0"], Gem::Specification.to_a.map(&:full_name)
  end

  def test_reinstalls_the_named_gem_on_a_second_run_but_not_its_dependency
    in_repo do
      installer.install("helper").await

      # the gem named on the command line is in the set's always_install, which
      # is exactly the list Gem::RequestSet#install_into refuses to skip; what
      # the resolution added beside it stays as it is
      again = installer.install("helper")
      assert_equal ["helper-1.0.0"], again.await.map(&:full_name)
    end.await

    Gem::Specification.reset
    assert_equal 1, Gem::Specification.find_all_by_name("tiny").size
  end

  def test_says_which_gem_nothing_in_the_repository_can_satisfy
    error = nil
    begin
      in_repo { installer.install("nope") }.await
    rescue Gem::UnsatisfiableDependencyError => e
      error = e
    end

    refute_nil error
    assert_includes error.message, "user requested 'nope"
  end

  def test_refuses_a_gem_no_source_of_the_remote_domain_offers
    # The async transport is in, so a :remote install asks its sources; with
    # none configured the request fails on the dependency, not on a seam.
    saved = Gem.sources.to_a
    error = nil
    begin
      Gem.sources = []
      in_repo do
        Gem::DependencyInstaller.new(domain: :remote, install_dir: @home).install("helper")
      end.await
    rescue Gem::Exception => e
      error = e
    ensure
      Gem.sources = saved
    end

    refute_nil error
    assert_includes error.message, "user requested 'helper"
  end
end

class TestGemsRequestSet < Test::Unit::TestCase
  def build_local_gem(dir, name, version, deps: {})
    src = File.join dir, "src-#{name}-#{version}"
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
                   File.join(dir, "#{name}-#{version}.gem")
    end
  end

  def setup
    # absolute (the builders chdir before moving the built .gem)
    @dir  = File.expand_path File.join("tmp", "gem_request_set-#{Process.pid}")
    @repo = File.join @dir, "repo"
    FileUtils.mkdir_p @repo

    build_local_gem @repo, "tiny", "0.2.0"
    build_local_gem @repo, "helper", "1.0.0", deps: { "tiny" => "~> 0.1" }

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

  def in_repo(&block)
    saved = Dir.pwd
    Dir.chdir @repo
    begin
      block.call.__await__
    ensure
      Dir.chdir saved
    end
  end

  def test_sorts_the_resolved_requests_so_a_gem_comes_after_its_dependencies
    names = in_repo do
      set = Gem::Resolver::InstallerSet.new :local
      request_set = Gem::RequestSet.new Gem::Dependency.new("helper", ">= 0")

      # RequestSet#resolve hands the set its #remote=, and InstallerSet widens a
      # :local domain to :both under a true remote - which is why Gem's own
      # installer passes the set's own domain back, as here
      request_set.remote = set.consider_remote?
      # Gem::RequestSet#resolve is async (its solve awaits the sets), so
      # the call is awaited where it stands.
      request_set.resolve(set).await

      # the order Gem::Installer accepts: a gem's own dependencies first, while
      # #specs keeps the order the resolver answered in. #specs awaits the
      # full_spec fetches, so it answers a Promise here.
      sorted = request_set.sorted_requests.await.map(&:full_name)
      specs = request_set.specs.await.map(&:full_name).sort
      [sorted, specs]
    end.await

    assert_equal ["tiny-0.2.0", "helper-1.0.0"], names[0]
    assert_equal ["helper-1.0.0", "tiny-0.2.0"], names[1]
  end

  def test_installs_into_install_dir_without_consulting_the_installed_gems
    installed = in_repo do
      set = Gem::Resolver::InstallerSet.new :local
      set.ignore_installed = true
      request_set = Gem::RequestSet.new Gem::Dependency.new("helper", ">= 0")
      request_set.remote = set.consider_remote?
      request_set.resolve(set).await

      installed = request_set.install(install_dir: File.join(@dir, "elsewhere")).await
    end.await.map(&:full_name).sort

    assert_equal ["helper-1.0.0", "tiny-0.2.0"], installed
    assert_equal true, File.exist?(File.join(@dir, "elsewhere", "gems", "helper-1.0.0"))
  end
end
