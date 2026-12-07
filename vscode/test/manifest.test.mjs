// The manifest and its wiring agree: every command extension.js registers is
// contributed, every setting it reads is declared, and the activation design
// (onLanguage:ruby + the recorded choice, VS CODE.md §8.2) is what the
// manifest says. Cheap to check, and the kind of drift the extension grows
// silently otherwise.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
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
    const read = new Set([...extensionSource.matchAll(/"(opal\.(?:server|node|compiler|compile|run|browser|serve|test)\.[a-zA-Z]+|opal\.gemPaths)"/g)].map((m) => m[1]));
    // ENABLED_KEY is read through a constant: include what it names
    read.add("opal.server.enabled");
    assert.deepEqual([...read].sort(), declared);
  });

  test("the extension is a workspace extension with the vendor payload it runs", () => {
    assert.deepEqual(manifest.extensionKind, ["workspace"]);
    assert.equal(manifest.main, "./client/extension.js");
    assert.match(manifest.engines.vscode, /^\^1\.(9[0-9]|[1-9][0-9]{2,})\./);
  });
});
