// The manifest and its wiring agree: every command extension.js registers is
// contributed, every setting it reads is declared, and the activation design
// (onLanguage:ruby + the recorded choice, VS CODE.md §8.2) is what the
// manifest says. Cheap to check, and the kind of drift the extension grows
// silently otherwise.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { join, dirname } from "node:path";

const HERE = dirname(fileURLToPath(import.meta.url));
const manifest = JSON.parse(readFileSync(join(HERE, "..", "package.json"), "utf8"));
const extensionSource = readFileSync(join(HERE, "..", "client", "extension.js"), "utf8");

describe("the manifest", () => {
  test("registers on Ruby files, without re-registering the ruby language basics", () => {
    assert.deepEqual(manifest.activationEvents, ["onLanguage:ruby"]);
    const ruby = manifest.contributes.languages.find((l) => l.id === "ruby");
    assert.ok(ruby, "adds .opal to the ruby language");
    assert.ok(!ruby.configuration, "the built-in ruby extension keeps its language-configuration");
    assert.ok(!ruby.aliases, "and its aliases");
  });

  test("the commands match the ones extension.js registers", () => {
    const contributed = manifest.contributes.commands.map((c) => c.command).sort();
    const registered = [...extensionSource.matchAll(/registerCommand\("([^"]+)"/g)].map((m) => m[1]).sort();
    assert.deepEqual(contributed, registered);
    for (const command of contributed) {
      assert.match(manifest.contributes.commands.find((c) => c.command === command).title, /^Opal: /);
    }
  });

  test("every opal.* key the client reads is declared", () => {
    const declared = Object.keys(manifest.contributes.configuration.properties).sort();
    const read = new Set([...extensionSource.matchAll(/"(opal\.(?:server|node|compiler|compile|run|browser|serve|test|debug)\.[a-zA-Z]+|opal\.gemPaths)"/g)].map((m) => m[1]));
    // ENABLED_KEY is read through a constant: include what it names
    read.add("opal.server.enabled");
    assert.deepEqual([...read].sort(), declared);
  });

  test("the extension is a workspace extension with the vendor payload it runs", () => {
    assert.deepEqual(manifest.extensionKind, ["workspace"]);
    assert.equal(manifest.main, "./client/extension.js");
    assert.match(manifest.engines.vscode, /^\^1\.(9[0-9]|[1-9][0-9]{2,})\./);
  });

  test("the launch.json snippets point at the debug artifact (M-A)", () => {
    const contributed = manifest.contributes.debuggers.find((d) => d.type === "node");
    const snippet = contributed.configurationSnippets.find((s) => s.label.startsWith("Opal:"));
    assert.match(snippet.body.program, /\$\{workspaceFolder\}\/\.opal-debug\/.*\/index\.js/);
    assert.equal(snippet.body.stopOnEntry, true);
    assert.deepEqual(snippet.body.skipFiles, ["**/opal/*/corelib/**", "**/opal/*/runtime/**", "**/opal/*/opal.js"]);
    // the context menu keeps its order: Debug File sits right after Run File
    const context = manifest.contributes.menus["editor/context"];
    const order = context.filter((m) => m.group && m.group.startsWith("opal@")).map((m) => m.command);
    const at = order.indexOf("opal.runFile");
    assert.ok(at >= 0 && order[at + 1] === "opal.debugFile", order.join(", "));
  });

  test("the opal debug adapter is contributed, spawned off the vendor payload (M-B)", () => {
    const opal = manifest.contributes.debuggers.find((d) => d.type === "opal");
    assert.ok(opal, "type: opal is contributed");
    assert.equal(opal.runtime, "node");
    assert.equal(opal.program, "./vendor/opal-dap.mjs");
    assert.deepEqual(opal.configurationAttributes.launch.required, ["program"]);
    const snippet = opal.configurationSnippets.find((s) => s.body.type === "opal");
    assert.match(snippet.body.program, /\$\{workspaceFolder\}\/\.opal-debug\//);
    // The one-command entry point (B1): the Ruby-adapter variant rides the
    // same build, right after Debug File in both menus.
    const cmd = manifest.contributes.commands.find((c) => c.command === "opal.debugFileRuby");
    assert.equal(cmd.title, "Opal: Debug File (Ruby Adapter)");
    const palette = manifest.contributes.menus.commandPalette;
    assert.ok(palette.some((m) => m.command === "opal.debugFileRuby" && m.when === "editorLangId == ruby"));
    const order = manifest.contributes.menus["editor/context"]
      .filter((m) => m.group && m.group.startsWith("opal@")).map((m) => m.command);
    const at = order.indexOf("opal.debugFile");
    assert.ok(at >= 0 && order[at + 1] === "opal.debugFileRuby", order.join(", "));
  });

  test("the Marketplace presentation carries the Opal logo, not new artwork", () => {
    // vsce: the icon is a relative PNG of at least 128x128 (and never an SVG).
    assert.equal(manifest.icon, "images/icon.png");
    const png = readFileSync(join(HERE, "..", "images", "icon.png"));
    assert.equal(png.subarray(0, 8).toString("hex"), "89504e470d0a1a0a", "a PNG");
    const [width, height] = [png.readUInt32BE(16), png.readUInt32BE(20)];
    assert.ok(width >= 128 && height >= 128, `the icon is ${width}x${height}, the Marketplace wants >= 128x128`);
    // The listing renders README.md and CHANGELOG.md, and the notices travel
    // with the bundles; the banner is a colour, not a second image.
    for (const file of ["README.md", "CHANGELOG.md", "NOTICE.md", "LICENSE", "images/README.md"]) {
      assert.ok(existsSync(join(HERE, "..", file)), `${file} is missing`);
    }
    assert.match(manifest.galleryBanner.color, /^#[0-9a-f]{6}$/);
    assert.equal(manifest.markdown, "gfm");
    assert.equal(manifest.homepage, "https://opalrb.com");
    assert.match(manifest.bugs.url, /^https:\/\//);
    assert.match(readFileSync(join(HERE, "..", "images", "README.md"), "utf8"), /Opal logo by Elia Schito/);
    assert.match(readFileSync(join(HERE, "..", "README.md"), "utf8"), /no telemetry/i);
  });
});
