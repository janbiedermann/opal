// The Opal::Assets Rack middleware (stdlib/opal/assets.rb) served
// through exe/up: config.ru files `use Opal::Assets` and the middleware
// compiles, bundles and answers the .js requests. The runs use the rack
// builder stand-in of up_exe.test.mjs, extended with `use`, and each
// server lives in its own cwd (that cwd is the middleware's default
// project root). The Builder finds Opal's own sources because the spec
// runs the exe from the checkout (treeHome); the last test copies the
// exe OUT of the checkout, where the embedded payload is what makes the
// compile (and terser for the production compression) work.
import { test, describe, before, after } from "node:test";
import assert from "node:assert/strict";
import { copyFileSync, mkdtempSync, mkdirSync, readFileSync, writeFileSync, rmSync } from "node:fs";
import { gunzipSync } from "node:zlib";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { connect } from "node:net";
import { spawnSync, spawn } from "node:child_process";
import { OPAL_ROOT } from "../../../lib/opal/compiler/paths.mjs";

const UP = join(OPAL_ROOT, "exe", "up");
const DIR = mkdtempSync(join(tmpdir(), "opal-up-assets-"));
const CACHE = join(DIR, "cache");

// Rack::Builder stand-in with use/run (rack is not vendored; the same
// shape up_exe.test.mjs uses, plus the middleware chain).
const RACK_SHIM = `
module Rack
  class Builder
    def initialize(&block)
      @app = nil
      @middlewares = []
      instance_eval(&block) if block
    end

    def run(app)
      @app = app
    end

    def use(klass, *args, &block)
      @middlewares << [klass, args, block]
    end

    def to_app
      raise "No app run" if @app.nil?
      app = @app
      @middlewares.reverse.each { |(klass, args, block)| app = klass.new(app, *args, &block) }
      app
    end
  end
end
`;

const PONG_APP = `run lambda {|env|
  [200, { 'content-type' => 'text/plain', 'content-length' => '4' }, ['pong']]
}
`;

function upEnv(env) {
  return {
    ...process.env,
    OPAL_CACHE_DIR: CACHE,
    GEM_HOME: join(DIR, "gems"),
    GEM_PATH: join(DIR, "gems"),
    GEM_SPEC_CACHE: join(DIR, "spec-cache"),
    GEM_SOURCES: "",
    ...env,
  };
}

function writeFile(dir, name, source) {
  const path = join(dir, name);
  mkdirSync(join(path, ".."), { recursive: true });
  writeFileSync(path, source);
}

// A server run with its own project directory: RACK_SHIM + config.ru +
// the asset files, then exe/up -p 0 in that cwd. baseDir/exe override
// where the run lives and which bundle runs it (the standalone test
// copies the exe outside the checkout).
function startServer(name, { configRu, files = {}, env = {}, baseDir = DIR, exe = UP }) {
  const dir = join(baseDir, name);
  mkdirSync(join(dir, "rack"), { recursive: true });
  writeFile(dir, "rack/builder.rb", RACK_SHIM);
  writeFile(dir, "config.ru", configRu);
  for (const [file, source] of Object.entries(files)) writeFile(dir, file, source);
  const proc = spawn(process.execPath, [exe, "-p", "0"], { cwd: dir, env: upEnv(env), stdio: ["ignore", "pipe", "pipe"] });
  let log = "";
  proc.stdout.on("data", (d) => { log += d; });
  proc.stderr.on("data", (d) => { log += d; });
  return {
    dir,
    log: () => log,
    ready() {
      return new Promise((resolve, reject) => {
        const check = setInterval(() => {
          const m = log.match(/running on http:\/\/[\d.]+:(\d+)/);
          if (m) { clearInterval(check); resolve(Number(m[1])); }
        }, 100);
        const bail = setTimeout(() => { clearInterval(check); reject(new Error(`server did not start:\n${log}`)); }, 30000);
        proc.on("exit", (code) => { clearInterval(check); clearTimeout(bail); reject(new Error(`server exited ${code}:\n${log}`)); });
      });
    },
    stop() {
      proc.kill("SIGKILL");
      return new Promise((resolve) => { proc.once("exit", resolve); setTimeout(resolve, 3000); });
    },
  };
}

// A raw request (node:net): fetch/WHATWG URL normalizes ".." segments
// client-side (and transparently decodes gzip it asked for itself), so
// traversal and encoding probes put the request on the wire as written.
// The answer comes back as raw bytes.
function rawRequest(port, method, path, headers = {}) {
  return new Promise((resolve, reject) => {
    const sock = connect({ port, host: "127.0.0.1" });
    const chunks = [];
    sock.on("data", (d) => { chunks.push(d); });
    sock.on("end", () => resolve(Buffer.concat(chunks)));
    sock.on("error", reject);
    const extra = Object.entries(headers).map(([k, v]) => `${k}: ${v}\r\n`).join("");
    sock.end(`${method} ${path} HTTP/1.1\r\nHost: x\r\n${extra}Connection: close\r\n\r\n`);
  });
}

function rawGet(port, path, headers = {}) {
  return rawRequest(port, "GET", path, headers);
}

function splitRaw(res) {
  const cut = res.indexOf("\r\n\r\n");
  return { head: res.subarray(0, cut).toString(), body: res.subarray(cut + 4) };
}

// Module presence in the answer: unminified builds write
// Opal.modules["name"], terser-compressed ones Opal.modules.name.
function includesModule(js, name) {
  return js.includes(`Opal.modules["${name}"]`) || js.includes(`Opal.modules.${name}`);
}

// opal/assets boots with the exe/up bundle (tasks/up/bundle.mjs), so the
// config.rus can `use Opal::Assets` with no require: a require inside
// the Rack::Builder block compiles to an async arrow the sync
// instance_eval never joins (the stdlib sweep keeps it requirable too).
const ASSETS_APP = `use Opal::Assets

${PONG_APP}`;

const PROJECT_FILES = {
  "app.rb": `require 'greeter'\nputs Greeter.new.greet\n`,
  "greeter.rb": `class Greeter\n  def greet\n    'hello'\n  end\nend\n`,
  "secret.rb": `puts 'SECRET-LEAK'\n`,
};

describe("the Opal::Assets middleware over up", () => {
  before(() => {
    const build = spawnSync(process.execPath, [join(OPAL_ROOT, "tasks", "up.mjs")], { encoding: "utf8" });
    assert.equal(build.status, 0, build.stderr);
  });
  after(() => rmSync(DIR, { recursive: true, force: true }));

  test("compiles and serves a .js request, and passes the rest through", async (t) => {
    const server = startServer("default", { configRu: ASSETS_APP, files: PROJECT_FILES });
    t.after(() => server.stop());
    const port = await server.ready();
    const base = `http://127.0.0.1:${port}`;

    // The plain answer over a raw socket: fetch/undici asks for gzip
    // itself (and decodes it), which is exactly the variant switch this
    // test probes, so the bytes are compared as served.
    const plain = splitRaw(await rawGet(port, "/app.js"));
    assert.match(plain.head, /^HTTP\/1\.1 200/);
    assert.match(plain.head, /content-type: application\/javascript; charset=utf-8/i);
    assert.ok(!/content-encoding/i.test(plain.head), "no accept-encoding: plain body");
    const js = plain.body.toString();
    assert.ok(includesModule(js, "app"), "entry module bundled");
    assert.ok(includesModule(js, "greeter"), "require graph bundled");
    // the answer is a script a browser can just run: Opal's own runtime is
    // carried along and booted before the entry
    assert.ok(includesModule(js, "corelib/kernel"), "the runtime is carried");
    assert.match(js, /Opal\.load_normalized\("app"\)/);
    assert.ok(!js.includes("sourceMappingURL"), "production mode: no source map");
    assert.ok(!js.includes("/* Generated by Opal"), "production mode: terser-compressed bytes");
    assert.equal(/content-length: (\d+)/i.exec(plain.head)[1], String(plain.body.length));
    const etag = /etag: (.+)\r/i.exec(plain.head)[1];
    assert.ok(etag);

    // the gzip variant: the bytes inflate back to the plain answer
    const gz = splitRaw(await rawGet(port, "/app.js", { "Accept-Encoding": "gzip" }));
    assert.match(gz.head, /^HTTP\/1\.1 200/);
    assert.match(gz.head, /content-encoding: gzip/i);
    assert.match(gz.head, /vary: accept-encoding/i);
    const gzLen = Number(/content-length: (\d+)/i.exec(gz.head)[1]);
    assert.equal(gz.body.length, gzLen);
    assert.ok(gzLen < plain.body.length, "the gzip variant is smaller");
    assert.equal(gunzipSync(gz.body).toString(), js);
    assert.equal(/etag: (.+)\r/i.exec(gz.head)[1], etag, "the etag names the source bytes");

    // the cached answer is the same bytes: same etag
    const again = splitRaw(await rawGet(port, "/app.js"));
    assert.equal(/etag: (.+)\r/i.exec(again.head)[1], etag);

    // Accept-Encoding is read as tokens: gzip;q=0 refuses the variant,
    // a list that carries gzip takes it
    const refused = splitRaw(await rawGet(port, "/app.js", { "Accept-Encoding": "br, gzip;q=0" }));
    assert.ok(!/content-encoding/i.test(refused.head), "gzip;q=0 stays plain");
    assert.match(refused.head, /vary: accept-encoding/i);
    const brFirst = splitRaw(await rawGet(port, "/app.js", { "Accept-Encoding": "br, gzip" }));
    assert.match(brFirst.head, /content-encoding: gzip/i);

    // HEAD: the length header, no body
    const head = splitRaw(await rawRequest(port, "HEAD", "/app.js"));
    assert.match(head.head, /^HTTP\/1\.1 200/);
    assert.equal(/content-length: (\d+)/i.exec(head.head)[1], String(plain.body.length));
    assert.equal(head.body.length, 0);

    // If-None-Match: the current etag, `*` and a weak form answer 304
    // with no body and no body headers; a stale candidate takes the body
    const conditional = splitRaw(await rawGet(port, "/app.js", { "If-None-Match": etag }));
    assert.match(conditional.head, /^HTTP\/1\.1 304/);
    assert.ok(!/content-(length|type|encoding)/i.test(conditional.head), "a 304 describes no body");
    assert.equal(conditional.body.length, 0);
    // it still names the representation the client may reuse
    assert.ok(conditional.head.toLowerCase().includes(`etag: ${etag}`), `no etag in:\n${conditional.head}`);
    assert.match(conditional.head, /vary: accept-encoding/i);
    assert.match(splitRaw(await rawGet(port, "/app.js", { "If-None-Match": "*" })).head, /^HTTP\/1\.1 304/);
    assert.match(splitRaw(await rawGet(port, "/app.js", { "If-None-Match": `W/${etag}` })).head, /^HTTP\/1\.1 304/);
    assert.match(splitRaw(await rawGet(port, "/app.js", { "If-None-Match": '"other", "stale"' })).head, /^HTTP\/1\.1 200/);

    // a missing entry answers 500 as JavaScript that throws
    const missing = await fetch(`${base}/nothere.js`);
    assert.equal(missing.status, 500);
    assert.match(await missing.text(), /^throw new Error\("/);

    // non-asset requests reach the app
    const html = await fetch(`${base}/index.html`);
    assert.equal(html.status, 200);
    assert.equal(await html.text(), "pong");

    // production never revalidates: an edited source changes nothing
    writeFile(server.dir, "greeter.rb", `class Greeter\n  def greet\n    'changed now'\n  end\nend\n`);
    const afterEdit = splitRaw(await rawGet(port, "/app.js"));
    assert.ok(!afterEdit.body.toString().includes("changed now"), "the cached bytes stay");
    assert.equal(/etag: (.+)\r/i.exec(afterEdit.head)[1], etag);

    // and a failed build is cached with the rest: one broken entry cannot
    // make every later request pay the compile again. Its answer carries
    // no etag - a failure is never a conditional answer.
    writeFile(server.dir, "broken.rb", "require 'no-such-file-anywhere'\nputs 1\n");
    const broken = splitRaw(await rawGet(port, "/broken.js"));
    assert.match(broken.head, /^HTTP\/1\.1 500/, `unexpected answer: ${broken.body}`);
    assert.match(broken.body.toString(), /^throw new Error\("/);
    assert.ok(!/etag/i.test(broken.head), `a failure answers no etag:\n${broken.head}`);
    writeFile(server.dir, "broken.rb", "puts 1\n");
    const afterFix = splitRaw(await rawGet(port, "/broken.js"));
    assert.match(afterFix.head, /^HTTP\/1\.1 500/);
    assert.equal(afterFix.body.toString(), broken.body.toString());
  });

  test("development recompiles when a source changes", async (t) => {
    const server = startServer("dev-reload", {
      configRu: ASSETS_APP,
      files: PROJECT_FILES,
      env: { RACK_ENV: "development" },
    });
    t.after(() => server.stop());
    const port = await server.ready();

    const first = splitRaw(await rawGet(port, "/app.js"));
    const firstBody = first.body.toString();
    assert.match(firstBody, /hello/);
    const etag = /etag: (.+)\r/i.exec(first.head)[1];

    // the edit lands in the graph: the next request recompiles it
    writeFile(server.dir, "greeter.rb", `class Greeter\n  def greet\n    'changed now'\n  end\nend\n`);
    const second = splitRaw(await rawGet(port, "/app.js"));
    assert.match(second.body.toString(), /changed now/, "the changed source recompiled");
    const etag2 = /etag: (.+)\r/i.exec(second.head)[1];
    assert.notEqual(etag2, etag, "the new bytes carry a new etag");

    // and the conditional answer follows the new bytes
    assert.match(splitRaw(await rawGet(port, "/app.js", { "If-None-Match": etag })).head, /^HTTP\/1\.1 200/);
    assert.match(splitRaw(await rawGet(port, "/app.js", { "If-None-Match": etag2 })).head, /^HTTP\/1\.1 304/);

    // a file outside the graph is not stamped: touching it changes nothing
    writeFile(server.dir, "other.rb", "puts 1\n");
    const afterTouch = splitRaw(await rawGet(port, "/app.js"));
    assert.equal(/etag: (.+)\r/i.exec(afterTouch.head)[1], etag2);
    assert.equal(afterTouch.body.toString(), second.body.toString());

    // a source that stops compiling answers the error and keeps the last
    // good build in the cache, so the fix needs no restart
    writeFile(server.dir, "greeter.rb", "class Greeter\n  def greet\n    'oops\n  end\nend\n");
    const broken = splitRaw(await rawGet(port, "/app.js"));
    assert.match(broken.head, /^HTTP\/1\.1 500/);
    assert.match(broken.body.toString(), /^throw new Error\("/);
    assert.ok(!/etag/i.test(broken.head), "a failure answers no etag");
    writeFile(server.dir, "greeter.rb", `class Greeter\n  def greet\n    'back again'\n  end\nend\n`);
    const fixed = splitRaw(await rawGet(port, "/app.js"));
    assert.match(fixed.head, /^HTTP\/1\.1 200/);
    assert.match(fixed.body.toString(), /back again/);
  });

  test("refuses traversal in the request target", async (t) => {
    const server = startServer("traversal", { configRu: ASSETS_APP, files: PROJECT_FILES });
    t.after(() => server.stop());
    const port = await server.ready();
    // a secret file one level ABOVE the project root: traversal must
    // never read it (raw targets: fetch would normalize the segments)
    writeFile(DIR, "secret.rb", PROJECT_FILES["secret.rb"]);
    for (const path of ["/../secret.js", "/a/../secret.js", "/%2e%2e/secret.js", "/..%2Fsecret.js"]) {
      const res = await rawGet(port, path);
      assert.ok(!res.includes("SECRET-LEAK"), `${path} leaked the parent directory:\n${res.subarray(0, 200).toString()}`);
    }
  });

  test("the prefix form only serves under map_request_prefix", async (t) => {
    const server = startServer("prefix", {
      configRu: `use Opal::Assets, map_request_prefix: '/assets'\n\n${PONG_APP}`,
      files: PROJECT_FILES,
    });
    t.after(() => server.stop());
    const port = await server.ready();
    const base = `http://127.0.0.1:${port}`;

    const hit = await fetch(`${base}/assets/app.js`);
    assert.equal(hit.status, 200);
    assert.ok(includesModule(await hit.text(), "app"), "entry bundled under the prefix");

    const outside = await fetch(`${base}/app.js`);
    assert.equal(outside.status, 200);
    assert.equal(await outside.text(), "pong");

    // the prefix ends at a path boundary: /assetsfoo is not under it
    const near = await fetch(`${base}/assetsfoo/app.js`);
    assert.equal(near.status, 200);
    assert.equal(await near.text(), "pong");
  });

  test("runtime: false leaves the runtime and the boot to the page", async (t) => {
    const server = startServer("no-runtime", {
      configRu: `use Opal::Assets, runtime: false\n\n${PONG_APP}`,
      files: PROJECT_FILES,
    });
    t.after(() => server.stop());
    const port = await server.ready();

    const js = splitRaw(await rawGet(port, "/app.js")).body.toString();
    assert.ok(includesModule(js, "app"), "the project graph is still bundled");
    assert.ok(includesModule(js, "greeter"));
    // the page that loads Opal itself wants the project's modules only:
    // no runtime, and no boot line that would run them unasked
    assert.ok(!includesModule(js, "corelib/kernel"), "no runtime carried");
    assert.ok(!js.includes('Opal.load_normalized("app")'), "no boot line");
  });

  test("the project_load_path form white lists the project search", async (t) => {
    const files = {
      "lib/app.rb": `require 'greeter'\nputs Greeter.new.greet\n`,
      "lib/greeter.rb": PROJECT_FILES["greeter.rb"],
      "lib/use_set.rb": `require 'set'\nputs Set.new([1]).size\n`,
      "secret.rb": PROJECT_FILES["secret.rb"],
    };
    const server = startServer("whitelist", {
      configRu: `use Opal::Assets, project_load_path: ['lib']\n\n${PONG_APP}`,
      files,
    });
    t.after(() => server.stop());
    const port = await server.ready();
    const base = `http://127.0.0.1:${port}`;

    // entries and requires resolve from lib/ only
    const ok = await fetch(`${base}/app.js`);
    assert.equal(ok.status, 200);
    assert.ok(includesModule(await ok.text(), "greeter"), "the entry and its graph resolve from lib/");

    // Opal's own load path stays valid: a stdlib require bundles
    const stdlib = await fetch(`${base}/use_set.js`);
    assert.equal(stdlib.status, 200);
    assert.ok(includesModule(await stdlib.text(), "set"), "a stdlib require still bundles");

    // a blacklisted root file is refused, not bundled: the entry
    // outside lib is not even found
    const secret = await fetch(`${base}/secret.js`);
    assert.equal(secret.status, 500);
    assert.match(await secret.text(), /throw new Error/);

    // and a lib file requiring one fails the build
    writeFile(server.dir, "lib/sneaky.rb", "require '../secret'\nputs 1\n");
    const sneaky = await fetch(`${base}/sneaky.js`);
    assert.equal(sneaky.status, 500);
    assert.ok(!(await sneaky.text()).includes("SECRET-LEAK"));
  });

  test("a .js URL naming Opal's own tree belongs to the app", async (t) => {
    const server = startServer("loadpath", { configRu: ASSETS_APP, files: PROJECT_FILES });
    t.after(() => server.stop());
    const port = await server.ready();

    // the LOAD PATH stays the require space, not a URL space: a name that
    // resolves to a file outside the project root is not an asset
    for (const path of ["/set.js", "/corelib/array.js", "/opal/mini.js"]) {
      const res = splitRaw(await rawGet(port, path));
      assert.equal(res.body.toString(), "pong", `${path} reached the app:\n${res.head}`);
    }

    // the project's own entry still compiles...
    assert.match(splitRaw(await rawGet(port, "/app.js")).head, /^HTTP\/1\.1 200/);
    // ...and a name that resolves to no file at all stays the
    // middleware's: the JavaScript that throws is what a <script> tag wants
    const missing = splitRaw(await rawGet(port, "/nothere.js"));
    assert.match(missing.head, /^HTTP\/1\.1 500/);
    assert.match(missing.body.toString(), /^throw new Error\("/);

    // a decoded control character names no file: refused, not built
    for (const path of ["/a%00b.js", "/ta%0Ab.js"]) {
      const res = splitRaw(await rawGet(port, path));
      assert.equal(res.body.toString(), "pong", `${path} reached the app`);
    }
  });

  test("concurrent first requests share one answer", async (t) => {
    const server = startServer("concurrent", { configRu: ASSETS_APP, files: PROJECT_FILES });
    t.after(() => server.stop());
    const port = await server.ready();
    // the Rack call is synchronous, so exactly one build runs and every
    // waiting request sees the same asset - no lock, and this is the pin
    // that says so: one etag, one body, no half-written entry
    const answers = await Promise.all([1, 2, 3, 4, 5, 6].map(async () => splitRaw(await rawGet(port, "/app.js"))));
    const etag = /etag: (.+)\r/i.exec(answers[0].head)[1];
    for (const res of answers) {
      assert.match(res.head, /^HTTP\/1\.1 200/);
      assert.equal(/etag: (.+)\r/i.exec(res.head)[1], etag);
      assert.equal(res.body.toString(), answers[0].body.toString());
    }
  });

  // The repository's own example (examples/up) rides the same middleware:
// copying its real files into a run catches a config.ru that drifted
// from what the specs pin (the rack stand-in replaces the real builder
// the example's Gemfile installs, and its Gemfile is not copied).
const EXAMPLE = join(OPAL_ROOT, "examples", "up");

test("the examples/up app serves its browser side through the middleware", async (t) => {
  const files = {};
  for (const name of ["config.ru", "app.rb", "greeter.rb"]) {
    files[name] = readFileSync(join(EXAMPLE, name), "utf8");
  }
  const server = startServer("example", { configRu: files["config.ru"], files });
  t.after(() => server.stop());
  const port = await server.ready();

  // /app.js is the example's app.rb + greeter.rb, bundled
  const asset = splitRaw(await rawGet(port, "/app.js"));
  const js = asset.body.toString();
  assert.match(asset.head, /^HTTP\/1\.1 200/, js.slice(0, 400));
  assert.ok(includesModule(js, "app"), "the entry module is bundled");
  assert.ok(includesModule(js, "greeter"), "the require graph is bundled");
  assert.match(js, /compiled this from greeter\.rb/);

  // the index page reaches the app and loads that script
  const page = splitRaw(await rawGet(port, "/"));
  assert.match(page.head, /^HTTP\/1\.1 200/);
  assert.match(page.body.toString(), /<script src="\/app\.js"><\/script>/);

  // the example's own routes work behind the middleware
  const echo = splitRaw(await rawRequest(port, "POST", "/echo"));
  assert.match(echo.head, /^HTTP\/1\.1 200/);

  // and the conditional answer works for the example's bundle
  const etag = /etag: (.+)\r/i.exec(asset.head)[1];
  assert.match(splitRaw(await rawGet(port, "/app.js", { "If-None-Match": etag })).head, /^HTTP\/1\.1 304/);
});

test("the example loads the live client only in development", async (t) => {
  const configRu = readFileSync(join(EXAMPLE, "config.ru"), "utf8");

  const prod = startServer("example-prod", { configRu, files: { "app.rb": readFileSync(join(EXAMPLE, "app.rb"), "utf8"), "greeter.rb": readFileSync(join(EXAMPLE, "greeter.rb"), "utf8") } });
  t.after(() => prod.stop());
  const prodPort = await prod.ready();
  const prodPage = splitRaw(await rawGet(prodPort, "/")).body.toString();
  assert.match(prodPage, /<script src="\/app\.js"><\/script>/);
  assert.ok(!prodPage.includes("__opal_live__"), "no live client in the production page");

  const dev = startServer("example-dev", {
    configRu,
    files: { "app.rb": readFileSync(join(EXAMPLE, "app.rb"), "utf8"), "greeter.rb": readFileSync(join(EXAMPLE, "greeter.rb"), "utf8") },
    env: { RACK_ENV: "development" },
  });
  t.after(() => dev.stop());
  const devPort = await dev.ready();
  const devPage = splitRaw(await rawGet(devPort, "/")).body.toString();
  assert.match(devPage, /<script src="\/__opal_live__\/client\.js"><\/script>/);

  // and the channel it points at is live for the example's own app
  assert.match(splitRaw(await rawGet(devPort, "/app.js")).head, /^HTTP\/1\.1 200/);
  const frames = [];
  const ws = new WebSocket(`ws://127.0.0.1:${devPort}/__opal_live__`);
  t.after(() => ws.close());
  ws.addEventListener("message", (e) => frames.push(String(e.data)));
  await liveFrame(frames, "hello", 10000, dev.log());
});

// Wait for a frame of the given type to arrive on the live socket (the
// frames land after the open handshake, and the reload one lands on the
// poll interval, so both are awaited rather than assumed).
function liveFrame(frames, type, ms, context) {
  return new Promise((resolve, reject) => {
    const bail = setTimeout(() => {
      clearInterval(poll);
      reject(new Error(`no "${type}" frame in ${JSON.stringify(frames)}:\n${context}`));
    }, ms);
    const poll = setInterval(() => {
      const found = frames.find((frame) => frame.includes(type));
      if (!found) { return; }
      clearTimeout(bail);
      clearInterval(poll);
      resolve(found);
    }, 50);
  });
}

// The live socket of a page: it opens, and its frames are recorded.
function openLive(port, log) {
  const frames = [];
  const ws = new WebSocket(`ws://127.0.0.1:${port}/__opal_live__`);
  ws.addEventListener("message", (e) => frames.push(String(e.data)));
  const opened = new Promise((resolve, reject) => {
    const bail = setTimeout(() => reject(new Error(`the live socket never opened:\n${log()}`)), 10000);
    ws.addEventListener("open", () => { clearTimeout(bail); resolve(); });
    ws.addEventListener("error", () => { clearTimeout(bail); reject(new Error(`the live socket failed:\n${log()}`)); });
  });
  return { ws, frames, opened };
}

test("the dev live channel swaps the changed module in place", async (t) => {
  const server = startServer("live-swap", {
    configRu: ASSETS_APP,
    files: PROJECT_FILES,
    env: { RACK_ENV: "development" },
  });
  t.after(() => server.stop());
  const port = await server.ready();

  // the browser client: served verbatim (no cache, not a Builder entry)
  const client = splitRaw(await rawGet(port, "/__opal_live__/client.js"));
  assert.match(client.head, /^HTTP\/1\.1 200/);
  assert.match(client.head, /content-type: application\/javascript/i);
  assert.match(client.head, /cache-control: no-cache/i);
  assert.match(client.body.toString(), /new WebSocket\(url\)/);
  assert.match(client.body.toString(), /Opal\.load_normalized/);

  const page = openLive(port, server.log());
  t.after(() => page.ws.close());
  await page.opened;
  await liveFrame(page.frames, "hello", 5000, server.log());

  // a graph is only watched once a page has asked for it: build, then edit
  assert.match(splitRaw(await rawGet(port, "/app.js")).head, /^HTTP\/1\.1 200/);
  writeFile(server.dir, "greeter.rb", `class Greeter\n  def greet\n    'edited live'\n  end\nend\n`);
  const frame = JSON.parse(await liveFrame(page.frames, '"update"', 10000, server.log()));

  // only the module that moved is pushed - the entry that requires it did
  // not change - and it comes as the runtime's own registration. The
  // entry name rides along so the page can replay its own top-level work.
  assert.equal(frame.entry, "app");
  assert.deepEqual(frame.modules.map((mod) => mod.name), ["greeter"]);
  assert.match(frame.modules[0].source, /^Opal\.modules\["greeter"\] = function\(Opal\)/);
  assert.match(frame.modules[0].source, /edited live/);

  // one frame per change (a mid-edit file cannot spin the page), and the
  // next request takes the same rebuilt bundle
  await new Promise((resolve) => setTimeout(resolve, 1000));
  assert.equal(page.frames.filter((raw) => raw.includes('"update"')).length, 1, JSON.stringify(page.frames));
  assert.match(splitRaw(await rawGet(port, "/app.js")).body.toString(), /edited live/);
});

test("a graph that changes shape reloads the page instead", async (t) => {
  const server = startServer("live-shape", {
    configRu: ASSETS_APP,
    files: PROJECT_FILES,
    env: { RACK_ENV: "development" },
  });
  t.after(() => server.stop());
  const port = await server.ready();

  const page = openLive(port, server.log());
  t.after(() => page.ws.close());
  await page.opened;

  assert.match(splitRaw(await rawGet(port, "/app.js")).head, /^HTTP\/1\.1 200/);
  // the new file first: an edit naming it before it exists would fail the
  // build, and this test is about the graph gaining a module
  writeFile(server.dir, "extra.rb", `puts 'extra'\n`);
  writeFile(server.dir, "app.rb", `require 'greeter'\nrequire 'extra'\nputs Greeter.new.greet\n`);

  // a page cannot grow a module in place (it never registered, and the
  // load order is part of the bundle), so the whole page comes back
  const raw = await liveFrame(page.frames, '"reload"', 10000, server.log());
  assert.match(raw, /graph changed/);
  assert.ok(!page.frames.some((frame) => frame.includes('"update"')), JSON.stringify(page.frames));

  const bundle = splitRaw(await rawGet(port, "/app.js"));
  assert.match(bundle.head, /^HTTP\/1\.1 200/);
  assert.match(bundle.body.toString(), /Opal\.modules\["extra"\]/);
});

test("a failed build reloads the page once, not every poll", async (t) => {
  const server = startServer("live-broken", {
    configRu: ASSETS_APP,
    files: PROJECT_FILES,
    env: { RACK_ENV: "development" },
  });
  t.after(() => server.stop());
  const port = await server.ready();

  const page = openLive(port, server.log());
  t.after(() => page.ws.close());
  await page.opened;

  assert.match(splitRaw(await rawGet(port, "/app.js")).head, /^HTTP\/1\.1 200/);
  writeFile(server.dir, "greeter.rb", `require 'no-such-file'\n`);

  // the build died: nothing can be swapped, and the reloaded page gets the
  // JavaScript-that-throws answer naming the error
  const raw = await liveFrame(page.frames, '"reload"', 10000, server.log());
  assert.match(raw, /build failed/);
  await new Promise((resolve) => setTimeout(resolve, 1500));
  assert.equal(page.frames.filter((frame) => frame.includes('"reload"')).length, 1, JSON.stringify(page.frames));
  const broken = splitRaw(await rawGet(port, "/app.js"));
  assert.match(broken.head, /^HTTP\/1\.1 500/);
  assert.match(broken.body.toString(), /no-such-file/);

  // and the fix is pushed as a module again (the last good graph is still
  // the base the new build is diffed against)
  writeFile(server.dir, "greeter.rb", `class Greeter\n  def greet\n    'fixed'\n  end\nend\n`);
  const frame = JSON.parse(await liveFrame(page.frames, "\"update\"", 10000, server.log()));
  assert.deepEqual(frame.modules.map((mod) => mod.name), ["greeter"]);
});

test("a page that cannot apply an update falls back to the whole bundle", async (t) => {
  const server = startServer("live-fallback", {
    configRu: ASSETS_APP,
    files: PROJECT_FILES,
    env: { RACK_ENV: "development" },
  });
  t.after(() => server.stop());
  const port = await server.ready();

  // two pages, one bundle: the one that reports a failure reloads, the
  // other keeps its in-place swap
  const broken = openLive(port, server.log());
  const healthy = openLive(port, server.log());
  t.after(() => { broken.ws.close(); healthy.ws.close(); });
  await Promise.all([broken.opened, healthy.opened]);

  assert.match(splitRaw(await rawGet(port, "/app.js")).head, /^HTTP\/1\.1 200/);
  writeFile(server.dir, "greeter.rb", `class Greeter\n  def greet\n    'patched'  \n  end\nend\n`);
  const raw = await liveFrame(healthy.frames, '"update"', 10000, server.log());
  const seq = JSON.parse(raw).seq;
  assert.ok(Number.isInteger(seq) && seq > 0, `no sequence number in ${raw}`);

  // the client's own report: it could not run what it was handed
  broken.ws.send(JSON.stringify({ type: "failed", seq: seq, error: "no Opal runtime to patch" }));
  const fallback = JSON.parse(await liveFrame(broken.frames, '"reload"', 10000, server.log()));
  assert.match(fallback.reason, new RegExp(`update ${seq} failed`));

  // the healthy page is never told to reload, and the sequence keeps
  // ordering the frames: an older reload could not undo a newer swap
  await new Promise((resolve) => setTimeout(resolve, 1000));
  assert.ok(!healthy.frames.some((frame) => frame.includes('"reload"')), JSON.stringify(healthy.frames));
});

test("the live channel and its client script are development only", async (t) => {
  const server = startServer("live-prod", { configRu: ASSETS_APP, files: PROJECT_FILES });
  t.after(() => server.stop());
  const port = await server.ready();

  // production: the script URL is just another asset name, and there is
  // no such entry - the live client is never handed out
  const res = splitRaw(await rawGet(port, "/__opal_live__/client.js"));
  assert.match(res.head, /^HTTP\/1\.1 500/);
  assert.match(res.body.toString(), /^throw new Error\("/);
  assert.ok(!res.body.toString().includes("new WebSocket"), "the live client is not served");

  // and the upgrade belongs to the app, not to the middleware
  const frame = await new Promise((resolve) => {
    const ws = new WebSocket(`ws://127.0.0.1:${port}/__opal_live__`);
    const bail = setTimeout(() => resolve(false), 4000);
    ws.addEventListener("message", (e) => { clearTimeout(bail); resolve(String(e.data)); });
    ws.addEventListener("error", () => { clearTimeout(bail); resolve(false); });
    t.after(() => ws.close());
  });
  assert.equal(frame, false, "the middleware does not claim the upgrade in production");
});

test("RACK_ENV=development compiles with a source map", async (t) => {
    const server = startServer("dev", { configRu: ASSETS_APP, files: PROJECT_FILES, env: { RACK_ENV: "development" } });
    t.after(() => server.stop());
    const port = await server.ready();
    const res = await fetch(`http://127.0.0.1:${port}/app.js`);
    assert.equal(res.status, 200);
    const js = await res.text();
    assert.ok(js.includes("sourceMappingURL=data:application/json"), "inline source map in dev mode");
    assert.ok(js.includes('Opal.modules["app"]'));
  });

  // The payload route: the exe copied away from any checkout still compiles
  // (paths.mjs unpacks the embedded opal/ and stdlib/ trees for the Builder)
  // and still compresses (the payload's lib/opal/dependencies tree is what
  // cli/minify.mjs' createRequire seed finds terser in). The bundle must
  // carry no path of the machine that built it, either.
  test("a copy outside the checkout compiles and minifies from its payload", async (t) => {
    assert.ok(!readFileSync(UP, "utf8").includes(OPAL_ROOT), "no build-machine path baked in");

    const vendor = mkdtempSync(join(tmpdir(), "opal-up-assets-vendor-"));
    t.after(() => rmSync(vendor, { recursive: true, force: true }));
    const exe = join(vendor, "up");
    copyFileSync(UP, exe);

    const server = startServer("standalone", {
      configRu: ASSETS_APP,
      files: PROJECT_FILES,
      baseDir: vendor,
      exe,
      env: { OPAL_CACHE_DIR: join(vendor, "cache") },
    });
    t.after(() => server.stop());
    const port = await server.ready();

    const plain = splitRaw(await rawGet(port, "/app.js"));
    assert.match(plain.head, /^HTTP\/1\.1 200/);
    const js = plain.body.toString();
    assert.ok(includesModule(js, "app"), "compiled through the unpacked payload");
    assert.ok(includesModule(js, "greeter"), "the require graph too");
    assert.ok(!js.includes("/* Generated by Opal"), "terser from the payload's dependencies tree");

    const gz = splitRaw(await rawGet(port, "/app.js", { "Accept-Encoding": "gzip" }));
    assert.match(gz.head, /content-encoding: gzip/i);
    assert.equal(gunzipSync(gz.body).toString(), js);
  });
});
