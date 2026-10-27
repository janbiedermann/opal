// The Opal::HtmlReload Rack middleware (stdlib/opal/html_reload.rb)
// over up: it rides the Opal::Assets live channel, so an HTML file
// that moves answers the channel's reload frame ("html changed") and
// the open page takes location.reload(). The runs share the rack
// builder stand-in of assets.test.mjs (extended with use/run) and each
// server lives in its own cwd, which is the middleware's default
// project root.
import { test, describe, before, after } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync, spawn } from "node:child_process";
import { OPAL_ROOT } from "../../../lib/opal/compiler/paths.mjs";

const UP = join(OPAL_ROOT, "exe", "up");
const DIR = mkdtempSync(join(tmpdir(), "opal-up-html-"));
const CACHE = join(DIR, "cache");

// The same Rack::Builder stand-in the assets suite runs on.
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

// The app owns its HTML (the middleware only watches files): index.html
// is read from disk on every request, so after the reload frame the
// following GET proves the new bytes really arrive.
const HTML_APP = `run lambda {|env|
  if env['PATH_INFO'] == '/'
    body = File.read('index.html')
    return [200, { 'content-type' => 'text/html', 'content-length' => body.bytesize.to_s }, [body]]
  end
  [404, { 'content-type' => 'text/plain', 'content-length' => '4' }, ['nope']]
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

function startServer(name, { configRu, files = {}, env = {} }) {
  const dir = join(DIR, name);
  writeFile(dir, "rack/builder.rb", RACK_SHIM);
  writeFile(dir, "config.ru", configRu);
  for (const [file, source] of Object.entries(files)) writeFile(dir, file, source);
  const proc = spawn(process.execPath, [UP, "-p", "0"], { cwd: dir, env: upEnv(env), stdio: ["ignore", "pipe", "pipe"] });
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

// A live-channel client (the HtmlReload middleware pushes through the
// Assets channel, so this is the same socket a dev page opens).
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

function liveFrame(frames, needle, ms, context) {
  return new Promise((resolve, reject) => {
    const bail = setTimeout(() => {
      clearInterval(poll);
      reject(new Error(`no frame with ${needle} in ${JSON.stringify(frames)}:\n${context}`));
    }, ms);
    const poll = setInterval(() => {
      const found = frames.find((frame) => frame.includes(needle));
      if (!found) { return; }
      clearTimeout(bail);
      clearInterval(poll);
      resolve(found);
    }, 50);
  });
}

const reloadFrames = (frames) => frames.filter((f) => f.includes('"reload"'));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// wait for a count to grow (frames keeps being pushed, so a snapshot
// would freeze it: the condition reads the live array every turn)
function waitFor(cond, ms, context) {
  return new Promise((resolve, reject) => {
    const bail = setTimeout(() => {
      clearInterval(poll);
      reject(new Error(`condition timed out:\n${context}`));
    }, ms);
    const poll = setInterval(() => {
      if (!cond()) { return; }
      clearTimeout(bail);
      clearInterval(poll);
      resolve();
    }, 50);
  });
}

describe("the Opal::HtmlReload middleware over up", () => {
  before(() => {
    const build = spawnSync(process.execPath, [join(OPAL_ROOT, "tasks", "up.mjs")], { encoding: "utf8" });
    assert.equal(build.status, 0, build.stderr);
  });
  after(() => rmSync(DIR, { recursive: true, force: true }));

  test("an edited HTML file reloads the open page (dev)", async (t) => {
    const server = startServer("edit", {
      configRu: "use Opal::Assets\nuse Opal::HtmlReload\n\n" + HTML_APP,
      files: { "index.html": "<p>v1 page</p>\n" },
      env: { RACK_ENV: "development" },
    });
    t.after(() => server.stop());
    const port = await server.ready();

    const page = openLive(port, server.log());
    await page.opened;
    await liveFrame(page.frames, "hello", 5000, server.log());

    let body = await (await fetch(`http://127.0.0.1:${port}/`)).text();
    assert.match(body, /v1 page/);

    // the html is not an Opal entry: the edit is answered by a reload
    // frame on the same channel, not an update frame with modules
    writeFile(server.dir, "index.html", "<p>v2 edited</p>\n");
    const frame = JSON.parse(await liveFrame(page.frames, '"reload"', 10000, server.log()));
    assert.equal(frame.reason, "html changed");
    assert.ok(!page.frames.some((f) => f.includes('"update"')), "no module update for an HTML file");

    // once per change, not once per poll
    await sleep(1000);
    assert.equal(reloadFrames(page.frames).length, 1, `frames: ${JSON.stringify(page.frames)}`);

    // and the page's following request takes the new bytes
    body = await (await fetch(`http://127.0.0.1:${port}/`)).text();
    assert.match(body, /v2 edited/);
  });

  test("a created and a removed HTML file both count as a change", async (t) => {
    const server = startServer("create", {
      configRu: "use Opal::Assets\nuse Opal::HtmlReload\n\n" + HTML_APP,
      files: { "index.html": "<p>base</p>\n" },
      env: { RACK_ENV: "development" },
    });
    t.after(() => server.stop());
    const port = await server.ready();

    const page = openLive(port, server.log());
    await page.opened;

    writeFile(server.dir, "extra.html", "<p>new file</p>\n");
    await liveFrame(page.frames, '"reload"', 10000, server.log());

    // the file only the page's directory holds is watched by the **
    // default glob; removing it moves the stamps again
    const before = reloadFrames(page.frames).length;
    rmSync(join(server.dir, "extra.html"));
    await waitFor(() => reloadFrames(page.frames).length > before, 10000, server.log());
  });

  test("html: picks the watched globs", async (t) => {
    const server = startServer("globs", {
      configRu: 'use Opal::Assets\nuse Opal::HtmlReload, html: "pages/*.page"\n\n' + HTML_APP,
      files: { "index.html": "<p>root</p>\n", "pages/a.page": "<p>one</p>\n" },
      env: { RACK_ENV: "development" },
    });
    t.after(() => server.stop());
    const port = await server.ready();

    const page = openLive(port, server.log());
    await page.opened;

    // the watched glob answers a reload...
    writeFile(server.dir, "pages/a.page", "<p>two</p>\n");
    await liveFrame(page.frames, '"reload"', 10000, server.log());

    // ...and the unwatched root file never does
    const seen = reloadFrames(page.frames).length;
    writeFile(server.dir, "index.html", "<p>root edited</p>\n");
    await sleep(1000);
    assert.equal(reloadFrames(page.frames).length, seen, `frames: ${JSON.stringify(page.frames)}`);
  });

  test("two HtmlReload instances keep their own watch", async (t) => {
    const server = startServer("twowatch", {
      configRu: "use Opal::Assets\n" +
        'use Opal::HtmlReload, html: "a/*.html"\n' +
        'use Opal::HtmlReload, html: "b/*.html"\n\n' + HTML_APP,
      files: { "a/one.html": "<p>a1</p>\n", "b/two.html": "<p>b1</p>\n" },
      env: { RACK_ENV: "development" },
    });
    t.after(() => server.stop());
    const port = await server.ready();

    const page = openLive(port, server.log());
    await page.opened;

    // each watcher answers for its own glob: a watch table keyed by the
    // reason would let the second attach silence the first
    writeFile(server.dir, "a/one.html", "<p>a2</p>\n");
    await liveFrame(page.frames, '"reload"', 10000, server.log());
    const first = reloadFrames(page.frames).length;

    writeFile(server.dir, "b/two.html", "<p>b2</p>\n");
    await waitFor(() => reloadFrames(page.frames).length > first, 10000,
      `frames: ${JSON.stringify(page.frames)}\n${server.log()}`);
  });

  test("production announces that reloading is off by design", async (t) => {
    const server = startServer("prod", {
      configRu: "use Opal::Assets\nuse Opal::HtmlReload\n\n" + HTML_APP,
      files: {
        "index.html": "<p>prod</p>\n",
        "app.rb": `puts 'served'\n`,
      },
    });
    t.after(() => server.stop());
    const port = await server.ready();

    // loaded where it can never push: it says so at boot, no silence
    await waitFor(() => /live HTML reload is development-only/.test(server.log()), 5000, server.log());
    assert.match(server.log(), /RACK_ENV=production/);

    const body = await (await fetch(`http://127.0.0.1:${port}/`)).text();
    assert.match(body, /prod/);
    const js = await (await fetch(`http://127.0.0.1:${port}/app.js`)).text();
    assert.match(js, /Opal\.modules/);
    // the live channel is dev-only (the Assets rule): no socket to
    // push to
    await assert.rejects(
      new Promise((resolve, reject) => {
        const ws = new WebSocket(`ws://127.0.0.1:${port}/__opal_live__`);
        ws.addEventListener("open", () => resolve("opened"));
        ws.addEventListener("error", () => reject(new Error("no upgrade in production")));
        setTimeout(() => reject(new Error("the socket hung")), 5000).unref?.();
      }),
      /no upgrade/,
    );
  });

  test("the documented `use ... if RACK_ENV` guard keeps production quiet", async (t) => {
    const server = startServer("guarded", {
      configRu: "use Opal::Assets\nuse Opal::HtmlReload if (ENV['RACK_ENV'] || 'production') != 'production'\n\n" + HTML_APP,
      files: { "index.html": "<p>guarded</p>\n" },
    });
    t.after(() => server.stop());
    const port = await server.ready();

    const body = await (await fetch(`http://127.0.0.1:${port}/`)).text();
    assert.match(body, /guarded/);
    // the guard means the line never runs there: nothing to announce
    await sleep(1000);
    assert.ok(!/HTML reload/.test(server.log()), `log: ${server.log()}`);
  });

  test("in development WITHOUT Opal::Assets the first request raises", async (t) => {
    const server = startServer("alone", {
      configRu: "use Opal::HtmlReload\n\n" + HTML_APP,
      files: { "index.html": "<p>alone</p>\n" },
      env: { RACK_ENV: "development" },
    });
    t.after(() => server.stop());
    const port = await server.ready();

    // no silent watching of files whose changes reach no page: the
    // handler's rescue turns the raise into 500 + a logged message
    const res = await fetch(`http://127.0.0.1:${port}/`);
    assert.equal(res.status, 500);
    await waitFor(() => /Opal::HtmlReload needs the Opal::Assets middleware/.test(server.log()), 5000, server.log());
    assert.match(server.log(), /__opal_live__\/client\.js/);
  });

  test("the `use` order does not matter", async (t) => {
    const server = startServer("order", {
      // written FIRST, so this middleware initializes LAST (Rack
      // builds inside-out): the attach at the first request covers it
      configRu: "use Opal::HtmlReload\nuse Opal::Assets\n\n" + HTML_APP,
      files: { "index.html": "<p>first</p>\n" },
      env: { RACK_ENV: "development" },
    });
    t.after(() => server.stop());
    const port = await server.ready();

    const page = openLive(port, server.log());
    await page.opened;

    writeFile(server.dir, "index.html", "<p>second</p>\n");
    await liveFrame(page.frames, '"reload"', 10000, server.log());
  });
});
