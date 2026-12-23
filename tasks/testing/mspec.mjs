// Runs MSpec suites (ruby/spec, spec/opal) with exe/opal.
//
// Environment: SUITE (ruby/opal), PATTERN (a glob of spec files), RUBYSPECS
// (with PATTERN: only files listed in spec/selection/common), RANDOM_SEED,
// INVERT_RUNNING_MODE, LIST_UNUSED_FILTERS, BM (benchmark mode).
import { readFileSync, writeFileSync, mkdirSync, existsSync, statSync } from "node:fs";
import { join } from "node:path";
import { glob } from "./glob.mjs";
import { ROOT, envData, hostOs, randomSeed, runOpal } from "./common.mjs";

export const STUBS = [
  "mspec/helpers/tmp",
  "mspec/helpers/environment",
  "a_file",
  "lib/spec_helper",
  "mspec/commands/mspec-run",
  // Its require_relative points at the ruby/spec repository's tool/lib
  // (mspec is normally vendored there); standalone, the builder misses it.
  // Only the --launchable-test-reports flag uses it, which we never pass.
  "mspec/runner/formatters/launchable",
  // The CHECK_LEAKS actions require it (a build-time literal); we never
  // set those ENVs, so the Fiddle uses inside never run.
  "fiddle",
  // syntax_error_spec requires this fixture, which is deliberately broken
  // Ruby; the builder compiles literal requires at build time, so stub it
  // (the example that needs the real SyntaxError is filtered).
  "ruby/core/exception/fixtures/syntax_error",
  // language/method_spec requires it inside a helper lambda (a build-time
  // literal); Ripper specs are not selected, the two Ripper examples in
  // that spec are filtered.
  "ripper",
];

const isDirectory = (path) => existsSync(path) && statSync(path).isDirectory();

// The spec files of a suite (or PATTERN). The common set is in
// spec/selection/common; spec/selection/<platform> then excludes or adds
// specs for one platform ("!" lines are exclusions). A bun leg drives the
// node driver, so it inherits the node selection and layers its own
// (spec/selection/bun) on top of it.
export function platformSelections(platform) {
  if (platform === "bun") return ["node", "bun"];
  return [platform === "nodejs" ? "node" : platform];
}

export function specFiles(env, platform = "nodejs") {
  const excepting = [];
  const lines = ["common", ...platformSelections(platform)].flatMap((name) => {
    const file = join(ROOT, "spec", "selection", name);
    if (!existsSync(file)) return [];
    return readFileSync(file, "utf8").split("\n").map((l) => l.trim());
  }).filter((l) => {
    if (l.startsWith("#") || l === "") return false;
    if (l.startsWith("!")) {
      // A "!" line drops files from the selection - a directory entry expands
      // like a selected one (its *.rb files), a plain name takes "<name>.rb".
      const path = `spec/${l.replace("!", "")}`;
      if (isDirectory(join(ROOT, path))) excepting.push(...glob(`${path}/*.rb`));
      else excepting.push(`${path}.rb`);
      return false;
    }
    return true;
  });
  const expand = (path) => {
    path = `spec/${path}`;
    return isDirectory(join(ROOT, path)) ? glob(`${path}/*.rb`) : [`${path}.rb`];
  };
  const rubyspecs = lines.flatMap(expand).filter((f) => !excepting.includes(f));

  const add = (name, files) => {
    console.log(`Adding ${String(files.length).padStart(3)} files (${name})`);
    return files;
  };

  if (env.PATTERN) {
    let files = glob(env.PATTERN);
    if (env.RUBYSPECS) files = files.filter((f) => rubyspecs.includes(f));
    return add(`PATTERN=${env.PATTERN}`, files.sort());
  }
  // SUITE=opal still honours the platform selection's "!" exclusions, so a
  // runner can drop the files it cannot run (fs/process-based specs).
  if (env.SUITE === "opal")
    return add("spec/opal", glob("spec/{opal,lib/parser}/**/*_spec.rb").filter((f) => !excepting.includes(f)).sort());
  if (env.SUITE === "ruby") return add("spec/ruby", [...rubyspecs].sort());
  throw new Error("Please provide PATTERN (e.g. PATTERN=spec/ruby/core/numeric/**_spec.rb) or SUITE (ruby or opal)");
}

// The filter files for a suite and platform.
export function filterFiles(suite, platform, env) {
  const opalspecFilters = glob("spec/filters/**/*_opal.rb");
  if (suite === "opal") return opalspecFilters;
  // When we run an inverted test suite we should run only 'bugs'.
  // Unsupported features are not supported anyway
  const dirs = ["unsupported", "bugs", ...platformSelections(platform).map((s) => `platform/${s}`)];
  const pattern = env.INVERT_RUNNING_MODE ? "spec/filters/bugs/*.rb" : `spec/filters/{${dirs.join(",")}}/**/*.rb`;
  return glob(pattern).filter((f) => !opalspecFilters.includes(f));
}

function benchmarkPath() {
  mkdirSync(join(ROOT, "tmp", "bench"), { recursive: true });
  let index = 0;
  let path;
  do path = `tmp/bench/Spec${++index}`; while (existsSync(join(ROOT, path)));
  return path;
}

// Writes the Ruby file that loads the filters and specs and runs MSpec.
export function writeRunner(filename, filters, specs, env) {
  const strip = (files) => files.map((s) => `'${s.replace(/^spec\//, "")}'`);
  const filterRequires = strip(filters).map((s) => `require ${s}`).join("\n");
  const specNames = strip(specs);
  const benchmark = env.BM_FILEPATH ? `OpalBM.main.register(${parseInt(env.BM, 10)}, '${env.BM_FILEPATH}')` : "";
  // The eval-based coverage specs (Coverage.start(lines: true, eval: true),
  // and the eval_code fixture's class_eval with a string) need the runtime
  // compiler. The dedicated COVERAGE=true PATTERN job gets it; the
  // full-matrix legs stay without it, so the specs that eval keep their
  // current answer there.
  const parser = env.COVERAGE && env.PATTERN ? "require 'opal-parser'\n" : "";
  const seed = randomSeed(env);

  mkdirSync(join(ROOT, "tmp"), { recursive: true });
  writeFileSync(join(ROOT, filename), `${envData(env)}

require 'opal/full'
require 'spec_helper'
require 'securerandom'
${parser}# Specs run with cwd = spec/; make the ruby_exe helper find the interpreter.
Object.const_set(:RUBY_EXE, File.expand_path(RUBY_EXE, "${ROOT}"))
${benchmark}

${filterRequires}

${specNames.map((s) => `requirable_spec_file ${s}`).join("\n")}

MSpec.register_files [
  ${specNames.join(",\n  ")}
]

srand(${seed})
MSpec.randomize = true

# legacy MSpec
def frozen_error_class
  FrozenError
end

MSpec.process
OSpecFilter.main.unused_filters_message(list: ${!!env.LIST_UNUSED_FILTERS})
exit MSpec.exit_code
`);
}

// Runs an MSpec suite ("ruby" or "opal") on a platform; resolves to the
// exit status.
export async function mspec(suite, platform = "nodejs", baseEnv = process.env) {
  const filename = `tmp/mspec_${platform}.rb`;
  const env = { SUITE: suite, FORMATTER: platform, ...baseEnv };
  if (env.BM) env.BM_FILEPATH = benchmarkPath();
  if (!env.OPAL_PLATFORM_NAME) env.OPAL_PLATFORM_NAME = hostOs();
  writeRunner(filename, filterFiles(suite, platform, env), specFiles(env, platform), env);

  const stubs = STUBS.map((s) => `-s${s}`);
  // COVERAGE=true compiles everything with the coverage counters (the
  // library/coverage specs, and tasks/coverage.mjs measuring a suite).
  const coverage = env.COVERAGE ? ["--coverage"] : [];
  // Specs run with cwd = spec/ so that relative paths in ruby/spec (like
  // "../tmp" or paths relative to __FILE__) resolve as they do upstream.
  const status = await runOpal(["-q", join(ROOT, "tasks/testing/mspec_special_calls.mjs"), `-I${join(ROOT, "spec/mspec/lib")}`, `-I${join(ROOT, "spec")}`, `-I${join(ROOT, "lib")}`, ...stubs,
    `-R${platform}`, "-Dwarning", "-A", "--enable-source-location", ...coverage, join(ROOT, filename)],
  { env, cwd: join(ROOT, "spec") });
  if (env.BM_FILEPATH) {
    console.log(`Benchmark results have been written to ${env.BM_FILEPATH}`);
  }
  return status;
}
