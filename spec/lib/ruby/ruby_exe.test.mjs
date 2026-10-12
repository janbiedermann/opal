// The `ruby` command (exe/ruby.rb, built by tasks/ruby.mjs): build the
// bundle once, then run scripts through it the way CRuby's ruby would.
import { test, describe, before, after } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, rmSync, readdirSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import { OPAL_ROOT } from "../../../lib/opal/compiler/paths.mjs";
import { Compiler } from "../../../lib/opal/compiler/index.mjs";

const RUBY = join(OPAL_ROOT, "exe", "ruby");
const DIR = mkdtempSync(join(tmpdir(), "opal-ruby-exe-"));
// keep the runs out of the developer's own ~/.cache/opal-ruby
const CACHE = join(DIR, "cache");

// Writes SCRIPT in the temporary directory, returns its path.
function script(name, source) {
  writeFileSync(join(DIR, name), source);
  return join(DIR, name);
}

function ruby(...args) {
  return rubyEnv({}, ...args);
}

function rubyEnv(env, ...args) {
  return rubyIn(DIR, env, ...args);
}

// The same with another working directory: find_feature searches the current
// directory after $LOAD_PATH (lib/opal/exe/ruby.rb), and the tests share DIR,
// so a run that stays in DIR could load a file another test wrote there
// instead of an installed gem of the same name.
function rubyIn(cwd, env, ...args) {
  const run = spawnSync(process.execPath, [RUBY, ...args], {
    encoding: "utf8", cwd, env: { ...process.env, OPAL_CACHE_DIR: CACHE, ...env },
  });
  return { out: run.stdout, err: run.stderr, status: run.status };
}

function cacheEntries() {
  const dir = join(CACHE, "opal-ruby");
  return existsSync(dir) ? readdirSync(dir) : [];
}

describe("the ruby command", () => {
  before(() => {
    const build = spawnSync(process.execPath, [join(OPAL_ROOT, "tasks", "ruby.mjs")], { encoding: "utf8" });
    assert.equal(build.status, 0, build.stderr);
  });
  after(() => rmSync(DIR, { recursive: true, force: true }));

  test("-e runs a one-line script", () => {
    const r = ruby("-e", "puts 1 + 1");
    assert.equal(r.out, "2\n");
    assert.equal(r.status, 0);
  });

  test("several -e are joined, and the remaining arguments are the script's ARGV", () => {
    const r = ruby("-e", "x = 40", "-e", "puts x + ARGV[0].to_i", "2");
    assert.equal(r.out, "42\n");
  });

  test("runs a script file, with ARGV and __FILE__ set", () => {
    const file = script("argv_file.rb", 'puts "#{File.basename(__FILE__)} #{ARGV.inspect}"');
    const r = ruby(file, "a", "b");
    assert.equal(r.out, "argv_file.rb [\"a\", \"b\"]\n");
  });

  test("--version prints the engine version", () => {
    const r = ruby("--version");
    assert.match(r.out, /^opal \d+\.\d+\.\d+.*\[/);
    assert.equal(r.status, 0);
  });

  test("-c reports valid syntax", () => {
    const file = script("good.rb", "def foo\n  1\nend\n");
    const r = ruby("-c", file);
    assert.equal(r.out, "Syntax OK\n");
    assert.equal(r.status, 0);
  });

  test("-c reports broken syntax and fails", () => {
    const file = script("bad.rb", "def foo\n");
    const r = ruby("-c", file);
    assert.equal(r.status, 1);
    assert.match(r.err, /bad\.rb: /);
  });

  test("-r requires a library before the script", () => {
    const r = ruby("-r", "json", "-e", 'puts JSON.generate({ "a" => 1 })');
    assert.equal(r.out, '{"a":1}\n');
  });

  test("a script can require stdlib libraries at runtime", () => {
    const file = script("use_json.rb", "require 'json'\nputs JSON.dump([1, 2, 3])\n");
    const r = ruby(file);
    assert.equal(r.out, "[1,2,3]\n");
  });

  test("-I adds a directory to the load path", () => {
    writeFileSync(join(DIR, "helper.rb"), "THE_ANSWER = 42\n");
    const file = script("use_helper.rb", "require 'helper'\nputs THE_ANSWER\n");
    const r = ruby("-I", DIR, file);
    assert.equal(r.out, "42\n");
  });

  test("require_relative resolves against the script", () => {
    writeFileSync(join(DIR, "helper2.rb"), "HELPER2 = 'ok'\n");
    const file = script("use_relative.rb", "require_relative 'helper2'\nputs HELPER2\n");
    const r = ruby(file);
    assert.equal(r.out, "ok\n");
  });

  describe("the corelib the bundle carries", () => {
    // opal/full is built into the bundle, so a script gets these with no -I
    // and no require of their own.
    test("FileTest, Marshal and pack/unpack are there", () => {
      const file = script("corelib_features.rb", "print FileTest.exist?(__FILE__), Marshal.load(Marshal.dump([1, :a])), [1, 2].pack('C*'), 'ab'.unpack1('C')\n");
      const r = ruby(file);
      assert.equal(r.out, "true[1, \"a\"]\u0001\u000297", r.err);
    });

    // The frames are JavaScript ones: exe/ruby runs the script through eval,
    // so a script frame reports the bundle, not the .rb file. What matters
    // here is that caller_locations works at all, which needs the
    // Thread::Backtrace::Location class stdlib/thread.rb defines.
    test("caller_locations works (stdlib/thread.rb is loaded)", () => {
      const file = script("locs.rb", "loc = caller_locations.first\nputs [loc.class, loc.path.class, loc.lineno > 0, !loc.label.empty?].inspect\n");
      const r = ruby(file);
      assert.equal(r.out, "[Thread::Backtrace::Location, String, true, true]\n", r.err);
    });

    test("corelib files resolve inside the bundle at runtime", () => {
      const r = ruby("-e", "require 'corelib/file_test'; require 'opal/full'; puts ObjectSpace.is_a?(Module), Set[1, 2].size");
      assert.equal(r.out, "true\n2\n", r.err);
    });

    test("the stdlib and the port's lib answer from the bundle", () => {
      // OPAL_HOME left: the bundle carries the whole stdlib and lib/ as
      // requirable modules, so none of this needs a checkout or a $LOAD_PATH.
      const r = ruby("-e", "require 'uri'; require 'json'; require 'optparse'; require 'pathname'; require 'digest'; require 'digest/md5'; require 'singleton'; require 'forwardable'; require 'bundler'; puts [URI('http://example.com/y').host, JSON.generate([1, 2]), Pathname('a/b.txt').basename.to_s, Digest::MD5.hexdigest('x').length, OptionParser.new {}.class, Bundler::VERSION.class].join(' ')");
      assert.equal(r.out, "example.com [1,2] b.txt 32 OptionParser String\n", r.err);
    });

    test("the bundle carries its tree, not a path to the checkout", () => {
      // The exe must run with nothing beside it: it embeds the sources and
      // names no build checkout (tasks/ruby/bundle.mjs).
      const bundle = readFileSync(RUBY, "utf8");
      assert.match(bundle, /OPAL_COMPILED_BUNDLE/);
      assert.ok(!bundle.includes(OPAL_ROOT), "the bundle must not name the checkout it was built in");
    });
  });

  describe("installed gems", () => {
    // stdlib/rubygems.rb is built into the bundle, so a script needs no -I and
    // no require of its own to use a gem installed in GEM_HOME (GEMS.md M4).
    const GEM_HOME = join(DIR, "gem_home");
    const GEM_SRC = join(DIR, "gem_src");

    before(() => {
      mkdirSync(join(GEM_SRC, "lib"), { recursive: true });
      mkdirSync(join(GEM_SRC, "bin"), { recursive: true });
      writeFileSync(join(GEM_SRC, "lib", "tiny.rb"), "module Tiny\n  VERSION = '0.1.0'\nend\n");
      writeFileSync(join(GEM_SRC, "bin", "tiny"), "#!/usr/bin/env ruby\nrequire 'tiny'\nputs Tiny::VERSION\n");

      const build = script("build_tiny.rb", `
        Dir.chdir ARGV[0] do
          spec = Gem::Specification.new do |s|
            s.name = "tiny"
            s.version = "0.1.0"
            s.summary = "A tiny gem."
            s.authors = ["Opal"]
            s.license = "MIT"
            s.files = ["lib/tiny.rb", "bin/tiny"]
            s.executables = ["tiny"]
            s.require_paths = ["lib"]
          end
          Gem::Installer.at(Gem::Package.build(spec), install_dir: ENV["GEM_HOME"], wrappers: true).install
        end
      `);
      const r = rubyEnv({ GEM_HOME }, build, GEM_SRC);
      assert.equal(r.status, 0, r.err);
    });

    test("require finds a file an installed gem owns", () => {
      const r = rubyEnv({ GEM_HOME }, "-e", "require 'tiny'; puts Tiny::VERSION");
      assert.equal(r.out, "0.1.0\n", r.err);
    });

    test("the gem's own paths stay out of the load path until it is required", () => {
      const r = rubyEnv({ GEM_HOME }, "-e", "puts $LOAD_PATH.grep(/tiny/).size; require 'tiny'; puts $LOAD_PATH.grep(/tiny/).size");
      assert.equal(r.out, "0\n1\n", r.err);
    });

    test("the wrapper the installer wrote runs the gem's executable", () => {
      const r = rubyEnv({ GEM_HOME }, join(GEM_HOME, "bin", "tiny"));
      assert.equal(r.out, "0.1.0\n", r.err);
    });

    test("a feature no gem owns still fails to load", () => {
      const r = rubyEnv({ GEM_HOME }, "-e", "require 'not_there'");
      assert.equal(r.status, 1);
      assert.match(r.err, /cannot load such file -- not_there/);
    });

    test("the installed spec is found by name, with its version", () => {
      const r = rubyEnv({ GEM_HOME }, "-e", "puts Gem::Specification.find_by_name('tiny').full_name");
      assert.equal(r.out, "tiny-0.1.0\n", r.err);
    });
  });

  describe("installing a gem with its dependencies", () => {
    // The resolver and the install driver are built into the bundle too: one
    // run resolves a tree against a directory of .gem files, picks the version
    // the requirement allows rather than the newest, and installs the result
    // (GEMS.md M5, offline half).
    const HOME = join(DIR, "driver_home");
    const REPO = join(DIR, "driver_repo");
    let install;

    before(() => {
      for (const [name, version] of [["tiny", "0.1.0"], ["tiny", "0.2.0"], ["helper", "1.0.0"]]) {
        const src = join(REPO, `${name}-${version}`);
        mkdirSync(join(src, "lib"), { recursive: true });
        // helper loads its dependency, the way a real gem does
        const body = name === "helper" ? "require 'tiny'\n" : "";
        writeFileSync(join(src, "lib", `${name}.rb`), `${body}module ${name[0].toUpperCase()}${name.slice(1)}\n  VERSION = '${version}'\nend\n`);
      }

      const build = script("build_repo.rb", `
        require "fileutils"
        ARGV[1].split(",").each do |name_and_version|
          name, version = name_and_version.split ":"
          Dir.chdir File.join(ARGV[0], "#{name}-#{version}") do
            spec = Gem::Specification.new do |s|
              s.name = name
              s.version = version
              s.summary = "the #{name} gem"
              s.authors = ["Opal"]
              s.license = "MIT"
              s.files = ["lib/#{name}.rb"]
              s.require_paths = ["lib"]
              s.add_runtime_dependency "tiny", "~> 0.1.0" if name == "helper"
            end
            FileUtils.mv Gem::Package.build(spec), File.join(ARGV[0], "#{name}-#{version}.gem")
          end
        end
      `);
      const built = rubyIn(REPO, {}, build, REPO, "tiny:0.1.0,tiny:0.2.0,helper:1.0.0");
      assert.equal(built.status, 0, built.err);

      const at = script("install_helper.rb", `
        # await: *await*
        require "await"
        # Opal: DependencyInstaller#install awaits the resolver, so the call
        # is awaited; the awaits cannot sit in the block form of Dir.chdir
        # (an async block the block form never joins), so the process moves
        # into the repository and back around them.
        saved = Dir.pwd
        Dir.chdir ARGV[0]
        begin
          installed = Gem::DependencyInstaller
            .new(domain: :local, install_dir: ENV["GEM_HOME"])
            .install("helper").await
          puts installed.map {|spec| spec.full_name }.sort.join(" ")
        ensure
          Dir.chdir saved
        end
      `);
      install = rubyIn(REPO, { GEM_HOME: HOME }, at, REPO);
    });

    test("the run installs the set the resolver asked for", () => {
      // ~> 0.1.0 means the 0.x line below 0.2.0, so 0.2.0 stays out
      assert.equal(install.out.trim(), "helper-1.0.0 tiny-0.1.0", install.err);
      assert.ok(!existsSync(join(HOME, "gems", "tiny-0.2.0")), "installed beyond the resolved set");
    });

    test("what it installed loads by require, with no -I", () => {
      // from an unrelated directory: what finds the files is the gem, not -I
      // and not the cwd, which find_feature searches last
      const work = join(DIR, "driver_work");
      mkdirSync(work, { recursive: true });
      const r = rubyIn(work, { GEM_HOME: HOME }, "-e", "require 'helper'; puts Tiny::VERSION");
      assert.equal(r.out, "0.1.0\n", r.err);
    });
  });

  test("a precompiled .js feature is loaded as it stands", () => {
    // what a precompiled gem will put in its compiled/ tree (GEMS.md D7)
    const js = new Compiler("PRECOMP = 'from js'\n", { requirable: true, file: "precomp" }).compile();
    assert.match(js, /^Opal\.modules\["precomp"\]/);
    writeFileSync(join(DIR, "precomp.js"), js);
    const r = ruby("-I", DIR, "-e", "require 'precomp'; puts PRECOMP");
    assert.equal(r.out, "from js\n", r.err);
  });

  test("a plain .js library without an Opal module loads for its side effects", () => {
    // vendored UMD-style JS libraries used to be this kind of file: they
    // only set a global
    writeFileSync(join(DIR, "sideeffect.js"), "Opal.const_set(Opal.Object, 'SIDE_EFFECT', 'ran');");
    const r = ruby("-I", DIR, "-e", "require 'sideeffect'; require 'sideeffect'; puts SIDE_EFFECT");
    assert.equal(r.out, "ran\n", r.err);
  });

  test("a .rb feature wins over a .js one of the same name", () => {
    writeFileSync(join(DIR, "both.rb"), "BOTH = 'rb'\n");
    writeFileSync(join(DIR, "both.js"), "Opal.modules['both'] = function (Opal) { Opal.const_set(Opal.top, 'BOTH', 'js'); };");
    const r = ruby("-I", DIR, "-e", "require 'both'; puts BOTH");
    assert.equal(r.out, "rb\n", r.err);
  });

  test("the script's exit status propagates", () => {
    assert.equal(ruby("-e", "exit 3").status, 3);
    assert.equal(ruby("-e", 'raise "boom"').status, 1);
  });

  test("a missing script file fails like CRuby", () => {
    const r = ruby("no_such_file.rb");
    assert.equal(r.status, 1);
    assert.match(r.err, /ruby: .*No such file/);
  });

  test("-p and -n loop over ARGF", () => {
    const data = script("data.txt", "aa\nbb\n");
    const p = ruby("-p", "-e", '$_ = $_.gsub("a", "x")', data);
    assert.equal(p.out, "xx\nbb\n");
    const n = ruby("-n", "-e", "puts $_.chomp.upcase", data);
    assert.equal(n.out, "AA\nBB\n");
  });

  test("reads the script from stdin when given -", () => {
    const run = spawnSync(process.execPath, [RUBY, "-"], { encoding: "utf8", input: "puts :stdin\n", env: { ...process.env, OPAL_CACHE_DIR: CACHE } });
    assert.equal(run.stdout, "stdin\n");
    assert.equal(run.status, 0);
  });

  test("unknown options fail like CRuby", () => {
    const r = ruby("--bogus");
    assert.equal(r.status, 1);
    assert.match(r.err, /ruby: invalid option --bogus/);
  });

  test("-w, -W0 and -v set the warning level", () => {
    assert.equal(ruby("-w", "-e", "puts $VERBOSE.inspect").out, "true\n");
    assert.equal(ruby("-W0", "-e", "puts $VERBOSE.inspect").out, "nil\n");
    assert.equal(ruby("-e", "puts $VERBOSE.inspect").out, "false\n");
    assert.match(ruby("-v", "-e", "nil").out, /^opal \d/);
  });

  test("-w and -W<n> fix the :deprecated warning category at boot", () => {
    // CRuby: -w and -W2 turn the category on, -W0/-W1 and a plain run keep
    // it off, the flags run in order (-w -W0 answers false), and a runtime
    // $VERBOSE = true never moves it
    assert.equal(ruby("-w", "-e", "puts Warning[:deprecated]").out, "true\n");
    assert.equal(ruby("-W2", "-e", "puts Warning[:deprecated]").out, "true\n");
    assert.equal(ruby("-W1", "-e", "puts Warning[:deprecated]").out, "false\n");
    assert.equal(ruby("-W0", "-e", "puts Warning[:deprecated]").out, "false\n");
    assert.equal(ruby("-w", "-W0", "-e", "puts Warning[:deprecated]").out, "false\n");
    assert.equal(ruby("-e", "puts Warning[:deprecated]").out, "false\n");
    assert.equal(ruby("-e", "$VERBOSE = true; puts Warning[:deprecated]").out, "false\n");
  });

  describe("the compile cache", () => {
    test("caches the compiled script and its requires", () => {
      writeFileSync(join(DIR, "cached_lib.rb"), "CACHED = 'first'\n");
      const file = script("use_cached.rb", "require 'cached_lib'\nputs CACHED\n");
      assert.equal(ruby(file).out, "first\n");
      const entries = cacheEntries();
      assert.ok(entries.length >= 2, "the script and the required library are cached");
      // the second run reuses the entries: same output, nothing rewritten
      assert.equal(ruby(file).out, "first\n");
      assert.deepEqual(cacheEntries().sort(), entries.sort());
    });

    test("entries are keyed by content: an edited file recompiles", () => {
      writeFileSync(join(DIR, "cached_lib.rb"), "CACHED = 'second'\n");
      const file = script("use_cached.rb", "require 'cached_lib'\nputs CACHED\n");
      assert.equal(ruby(file).out, "second\n");
    });

    test("OPAL_CACHE_DISABLE skips reading and writing entries", () => {
      const file = script("nocache.rb", "require 'cached_lib'\nputs CACHED\n");
      const before = cacheEntries().length;
      const r = rubyEnv({ OPAL_CACHE_DISABLE: "1" }, file);
      assert.equal(r.out, "second\n");
      assert.equal(cacheEntries().length, before);
    });

    test("OPAL_COVERAGE instruments runtime-required features, and its entries are keyed apart", () => {
      const entriesBefore = cacheEntries().length;
      writeFileSync(join(DIR, "cov_lib.rb"), "COV_MARK = 'ok'\n");
      script("use_cov.rb", "# backtick_javascript: true\nrequire 'cov_lib'\nputs COV_MARK\nputs `Object.keys(Opal.coverage.counters).filter(function (k) { return k.indexOf('cov_lib') >= 0; }).length`\n");
      // the coverage run registers the library and counts it
      const covered = rubyEnv({ OPAL_COVERAGE: "1" }, "use_cov.rb");
      assert.equal(covered.out, "ok\n1\n", covered.err);
      // the same run uninstrumented answers 0 (Opal.coverage is always
      // loaded, the counters only get registered by instrumented compiles)
      assert.equal(ruby("use_cov.rb").out, "ok\n0\n");
      // (and the plain run compiled fresh instead of reusing the instrumented
      // entry: the script and the library each got a second entry, so the
      // options' coverage flag is part of the cache key)
      assert.equal(cacheEntries().length, entriesBefore + 4);
    });
  });
});
