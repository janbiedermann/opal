// Runs the Minitest suites (the tests in test/opal, and the Node.js
// integration tests in test/opal) with exe/opal.
//
// Environment: FILES (a glob of test files, cruby suite), RANDOM_SEED,
// USE_STRICT (node suite), COVERAGE (instrument the cruby suite).
import { writeFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import { glob } from "./glob.mjs";
import { ROOT, envData, randomSeed, runOpal } from "./common.mjs";
import { withHttpServer } from "./http_server.mjs";

const STUBS = ["optparse", "io/console", "timeout", "mutex_m", "rubygems", "monitor"].map((s) => `-s${s}`);

const OPAL_FILES = [
  "opal/test_benchmark.rb",
  "opal/test_io_buffer.rb",
  "opal/test_keyword.rb",
  "opal/test_base64.rb",
  "opal/test_openuri.rb",
  "opal/test_net_http_client.rb",
  "opal/test_net_http_server.rb",
  "opal/test_uri.rb",
  "opal/test_coverage_eval.rb",
  "opal/unsupported_and_bugs.rb",
  "opal/test_matrix.rb",
  "opal/promisev2/test_always.rb",
  "opal/promisev2/test_error.rb",
  "opal/promisev2/test_rescue.rb",
  "opal/promisev2/test_then.rb",
  "opal/promisev2/test_trace.rb",
  "opal/promisev2/test_value.rb",
  "opal/promisev2/test_when.rb",
];

const NODE_FILES = [
  "opal-parser",
  "opal/test_dir.rb",
  "opal/test_env.rb",
  "opal/test_error.rb",
  "opal/test_file.rb",
  "opal/test_file_encoding.rb",
  "opal/test_io.rb",
  "opal/test_opal_builder.rb",
  "opal/test_string.rb",
  "opal/test_await.rb",
  "opal/test_tracepoint_end.rb",
  "opal/test_yaml.rb",
];

// The async gem suites (test/opal/test_gems_*): they run rubygems over the
// async Net::HTTP::Client against the in-process fixture server of
// test/gems_http_fixture.rb. A server is a node capability, so this batch
// runs on nodejs only. It needs the real optparse/timeout/tempfile/rubygems
// (rubygems itself reads them); tempfile is now real in both batches too,
// so this pass only stubs mutex_m and monitor, which minitest wants.
const GEMS_FILES = [
  "opal/test_gems_remote_fetcher.rb",
  "opal/test_gems_remote_source.rb",
  "opal/test_gems_source.rb",
  "opal/test_gems_compact_index_client.rb",
  "opal/test_gems_resolver.rb",
  "opal/test_gems_dependency_installer.rb",
  "opal/test_gems_pub_grub.rb",
  "opal/test_gems_bundler_units.rb",
];

const GEMS_STUBS = ["mutex_m", "monitor"].map((s) => `-s${s}`);

export function writeRunner(filename, files, env) {
  const seed = randomSeed(env);
  mkdirSync(join(ROOT, "tmp"), { recursive: true });
  writeFileSync(join(ROOT, filename), `        require 'opal-parser'
        ${envData(env)}
        srand(${seed})

        ${files.map((f) => `require '${f}'`).join("\n")}
`);
}

// The test/opal minitests, on a platform. The gem batch (GEMS_FILES) runs
// as a second pass with its own stubs, and only where a platform can run
// an HTTP server (nodejs).
export async function minitestCruby(platform = "nodejs", env = process.env) {
  let files;
  let gemsFiles = [];
  let includes;
  if (env.FILES) {
    // paths relative to the project root; unfiltered (the filters in
    // test/opal/unsupported_and_bugs.rb reopen classes of all the tests)
    const all = glob(env.FILES);
    gemsFiles = all.filter((f) => /(^|\/)test_gems_[a-z_]+\.rb$/.test(f));
    files = all.filter((f) => !gemsFiles.includes(f));
    includes = ["-Itmp", "-I."];
  } else {
    files = [...OPAL_FILES];
    gemsFiles = platform === "nodejs" ? [...GEMS_FILES] : [];
    includes = [];
  }
  let status = 0;
  // COVERAGE=true instruments the run (see tasks/testing/mspec.mjs); the
  // gems tests are skipped under coverage by tasks/coverage.mjs anyway.
  const coverage = env.COVERAGE ? ["--coverage"] : [];
  status |= await withHttpServer(async () => {
    if (files.length) {
      const filename = `tmp/minitest_cruby_${platform}.rb`;
      writeRunner(filename, files, env);
      return runOpal(["-Itest", "-Ilib", "-Ivendored-minitest", ...includes, ...STUBS, `-R${platform}`, "-Dwarning", "-A", "--enable-source-location", ...coverage, filename], { env });
    }
    return 0;
  });
  if (gemsFiles.length) {
    const filename = `tmp/minitest_gems_${platform}.rb`;
    status |= await withHttpServer(async () => {
      writeRunner(filename, ["test/unit", ...gemsFiles], env);
      return runOpal(["-Itest", "-Ilib", "-Ivendored-minitest", ...includes, ...GEMS_STUBS, `-R${platform}`, "-Dwarning", "-A", "--enable-source-location", ...coverage, filename], { env });
    });
  }
  return status;
}

// The Node.js integration tests (test/opal).
export function minitestNode(env = process.env) {
  const filename = "tmp/minitest_node_nodejs.rb";
  writeRunner(filename, NODE_FILES, env);
  const strict = env.USE_STRICT ? ["--use-strict"] : [];
  const coverage = env.COVERAGE ? ["--coverage"] : [];
  return runOpal(["-Itest", "-Ilib", "-Ivendored-minitest", ...STUBS, "-Rnodejs", "-Dwarning", "-A", "--enable-source-location", ...strict, ...coverage, filename], { env });
}
