// The `up` command (lib/opal/exe/up.rb, built by tasks/up.mjs): build the
// bundle once, then run Rack applications through it. The runs keep the
// machine's gems out (GEM_HOME/GEM_PATH to an empty temporary directory),
// so the config.ru's bare `run` answers from the Rack::Builder stand-in
// below: the loader searches the current directory, where each run's
// config.ru lives, so rack/builder.rb there is the feature that resolves.
// Rack::Handler::Up itself comes from the bundle.
import { test, describe, before, after } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync, spawn } from "node:child_process";
import { OPAL_ROOT } from "../../../lib/opal/compiler/paths.mjs";

const UP = join(OPAL_ROOT, "exe", "up");
const DIR = mkdtempSync(join(tmpdir(), "opal-up-exe-"));
// keep the runs out of the developer's own ~/.cache/opal-ruby
const CACHE = join(DIR, "cache");

// The stand-in for the rack gem's builder (rack is not vendored): the
// command wraps a config.ru in Rack::Builder.new do ... end.to_app.
const RACK_SHIM = `
module Rack
  class Builder
    def initialize(&block)
      @app = nil
      instance_eval(&block) if block
    end

    def run(app)
      @app = app
    end

    def to_app
      raise "No app run" if @app.nil?
      @app
    end
  end
end
`;

// A fresh working directory per run: find_feature searches the current
// directory, so config.rus and shims from one run must not answer another.
function runDir(name) {
  const dir = join(DIR, name);
  mkdirSync(join(dir, "rack"), { recursive: true });
  writeFileSync(join(dir, "rack", "builder.rb"), RACK_SHIM);
  return dir;
}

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

// A synchronous run (the problem paths exit on their own): UP in DIR plus
// ARGS, in its own cwd subdirectory.
function up(name, ...args) {
  const cwd = runDir(name);
  const run = spawnSync(process.execPath, [UP, ...args], { encoding: "utf8", cwd, env: upEnv({}) });
  return { out: run.stdout, err: run.stderr, status: run.status, cwd };
}

// A synchronous run against a written config.ru, in its own cwd.
function upFile(name, source, ...args) {
  const dir = runDir(name);
  writeFile(dir, "config.ru", source);
  const run = spawnSync(process.execPath, [UP, ...args], { encoding: "utf8", cwd: dir, env: upEnv({}) });
  return { out: run.stdout, err: run.stderr, status: run.status, dir };
}

function writeFile(dir, name, source) {
  writeFileSync(join(dir, name), source);
  return name;
}

// An async server run: spawn UP in its own cwd, resolve once the handler
// logged its listening line, and read the port it picked (the spec asks
// for -p 0, an ephemeral one).
function startServer(name, configRu) {
  const dir = runDir(name);
  if (configRu) writeFile(dir, "config.ru", configRu);
  const proc = spawn(process.execPath, [UP, "-p", "0"], { cwd: dir, env: upEnv({}), stdio: ["ignore", "pipe", "pipe"] });
  let log = "";
  proc.stdout.on("data", (d) => { log += d; });
  proc.stderr.on("data", (d) => { log += d; });
  return {
    proc,
    log: () => log,
    ready() {
      return new Promise((resolve, reject) => {
        const check = setInterval(() => {
          const m = log.match(/running on http:\/\/[\d.]+:(\d+)/);
          if (m) { clearInterval(check); resolve(Number(m[1])); }
        }, 100);
        const bail = setTimeout(() => { clearInterval(check); reject(new Error(`server did not start:\n${log}`)); }, 20000);
        proc.on("exit", (code) => { clearInterval(check); clearTimeout(bail); reject(new Error(`server exited ${code}:\n${log}`)); });
      });
    },
    stop() {
      proc.kill("SIGKILL");
      return new Promise((resolve) => { proc.once("exit", resolve); setTimeout(resolve, 3000); });
    },
  };
}

const PONG_APP = `run lambda {|env|
  [200, { 'content-type' => 'text/plain', 'content-length' => '4' }, ['pong']]
}
`;

describe("the up command", () => {
  before(() => {
    const build = spawnSync(process.execPath, [join(OPAL_ROOT, "tasks", "up.mjs")], { encoding: "utf8" });
    assert.equal(build.status, 0, build.stderr);
  });
  after(() => rmSync(DIR, { recursive: true, force: true }));

  test("--help prints the banner and exits 0", () => {
    const r = up("help", "--help");
    assert.match(r.out, /Usage: up \[options\] \[config\.ru\]/);
    assert.match(r.out, /-p, --port PORT/);
    assert.equal(r.status, 0);
  });

  test("--version prints the version and exits 0", () => {
    const r = up("version", "--version");
    assert.match(r.out, /^up \(opal stdlib\) \d+/);
    assert.equal(r.status, 0);
  });

  test("answers a missing config.ru with status 4", () => {
    const r = up("missing");
    assert.match(r.err, /^up: no rackup file at .*config\.ru/);
    assert.equal(r.status, 4);
  });

  test("answers a config.ru that runs no application with status 4", () => {
    const r = upFile("noapp", "puts 'no run here'\n", "-p", "0");
    assert.match(r.err, /No application defined/);
    assert.equal(r.status, 4);
  });

  test("answers a config.ru with a syntax error with status 4", () => {
    const r = upFile("broken", "run ->(env) { [200, {}, []\n", "-p", "0");
    assert.match(r.err, /^up: .*config\.ru: /m);
    assert.equal(r.status, 4);
  });

  // an app that raises at its own load: the queue's uncaught handler
  // reports it (full backtrace, status 1), as exe/ruby reports a
  // failing script
  test("an app that raises at boot gets the runtime report and status 1", () => {
    const r = upFile("boot_raise", `raise 'boom in app'\n${PONG_APP}`, "-p", "0");
    assert.match(r.err, /boom in app \(RuntimeError\)/);
    assert.equal(r.status, 1);
  });

  test("serves a Rack application over HTTP", async (t) => {
    const server = startServer("http", `
class App
  def call(env)
    if env['REQUEST_METHOD'] == 'POST'
      io = env['rack.input']
      io.rewind if io.respond_to?(:rewind)
      body = io ? io.read : ''
      return [200, { 'content-type' => 'text/plain', 'content-length' => body.bytesize.to_s }, [body]]
    end
    if env['REQUEST_METHOD'] == 'GET' && env['PATH_INFO'] == '/'
      return [200, { 'content-type' => 'text/plain', 'content-length' => '4' }, ['pong']]
    end
    [404, { 'content-type' => 'text/plain', 'content-length' => '4' }, ['nope']]
  end
end

run App.new
`);
    t.after(() => server.stop());
    const port = await server.ready();
    const base = `http://127.0.0.1:${port}`;
    let res = await fetch(`${base}/`);
    assert.equal(res.status, 200);
    assert.equal(await res.text(), "pong");
    res = await fetch(`${base}/echo`, { method: "POST", body: "up-body" });
    assert.equal(res.status, 200);
    assert.equal(await res.text(), "up-body");
    res = await fetch(`${base}/zzz`);
    assert.equal(res.status, 404);
    assert.equal(await res.text(), "nope");
  });

  test("upgrades a connection for rack.upgrade and echoes over WebSocket", async (t) => {
    const server = startServer("ws", `
module WSHandler
  class << self
    def on_message(client, data)
      client.write data
    end
  end
end

class WSApp
  def call(env)
    if env['rack.upgrade?'] == :websocket
      env['rack.upgrade'] = WSHandler
      return [0, {}, []]
    end
    [404, { 'content-type' => 'text/plain', 'content-length' => '4' }, ['nope']]
  end
end

run WSApp.new
`);
    t.after(() => server.stop());
    const port = await server.ready();
    const ws = new WebSocket(`ws://127.0.0.1:${port}/`);
    const got = await new Promise((resolve, reject) => {
      const bail = setTimeout(() => reject(new Error(`no WS echo:\n${server.log()}`)), 10000);
      ws.addEventListener("open", () => ws.send("hello-up"));
      ws.addEventListener("message", (e) => { clearTimeout(bail); ws.close(); resolve(String(e.data)); });
      ws.addEventListener("error", () => { clearTimeout(bail); reject(new Error(`WS error:\n${server.log()}`)); });
    });
    assert.equal(got, "hello-up");
  });

  test("the -l option sends the log to a file", async (t) => {
    const dir = runDir("logfile");
    writeFile(dir, "config.ru", PONG_APP);
    const logFile = join(dir, "up.log");
    const proc = spawn(process.execPath, [UP, "-p", "0", "-l", logFile], { cwd: dir, env: upEnv({}), stdio: ["ignore", "pipe", "pipe"] });
    t.after(() => { proc.kill("SIGKILL"); return new Promise((r) => { proc.once("exit", r); setTimeout(r, 3000); }); });
    let out = "";
    proc.stdout.on("data", (d) => { out += d; });
    proc.stderr.on("data", (d) => { out += d; });
    const port = await new Promise((resolve, reject) => {
      const check = setInterval(() => {
        let text = "";
        try { text = readFileSync(logFile, "utf8"); } catch {}
        const m = text.match(/running on http:\/\/[\d.]+:(\d+)/);
        if (m) { clearInterval(check); resolve(Number(m[1])); }
      }, 100);
      setTimeout(() => { clearInterval(check); reject(new Error(`no log line; output: ${out}`)); }, 20000);
    });
    const res = await fetch(`http://127.0.0.1:${port}/`);
    assert.equal(res.status, 200);
    assert.equal(await res.text(), "pong");
    assert.ok(!out.includes("running on"), "the running line went to the log file, not the console");
  });
});
