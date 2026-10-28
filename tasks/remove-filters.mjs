#!/usr/bin/env node
// Removes filters from spec/filters/**/*.rb, given either as arguments:
//
//   node tasks/remove-filters.mjs "Set#filter! yields every element" ...
//
// or piped from an inverted run:
//
//   RUBYSPECS=true INVERT_RUNNING_MODE=true node tasks/test.mjs mspec_ruby | node tasks/remove-filters.mjs
//
// This is to assist with removing a large group of filters spread around
// multiple files. In the piped format each filter is a line like:
//  1) "Set#filter! returns an Enumerator when passed no block"
//  2) "Set#filter! yields every element of self"
// (or `fails "..."` lines). In the output of an inverted run, only the
// list after "Expected N examples to fail:" counts (with a PATTERN the
// output also has the report of the examples that still fail, with their
// `fails "..."` lines).
import { readFileSync, writeFileSync } from "node:fs";
import { ROOT } from "./testing/common.mjs";
import { glob } from "./testing/glob.mjs";

process.chdir(ROOT);

let filters;
if (process.argv.length > 2) {
  // arguments answer as the quoted descriptions the filter files hold
  filters = process.argv.slice(2).map((f) => (/^".*"$/.test(f) ? f : `"${f}"`));
} else {
  // MSpec colorizes even through a pipe, so strip the SGR escapes; the ESC
  // goes through fromCharCode because a \x1b regex literal trips the lint
  const ansi = new RegExp(`${String.fromCharCode(0x1b)}\\[[0-9;]*m`, "g");
  let lines = readFileSync(0, "utf8").replace(ansi, "").split("\n");
  const list = lines.findIndex((line) => /^Expected \d+ examples to fail/.test(line));
  if (list !== -1) lines = lines.slice(list + 1);
  filters = lines
    .map((line) => (list !== -1 ? /^\s*\d+\) (".*")/ : /(?:\d+\)|fails) (".*")/).exec(line))
    .filter(Boolean)
    .map((m) => m[1]);
}
if (filters.length === 0) process.exit(0);

for (const path of glob("spec/filters/**/*.rb")) {
  const lines = readFileSync(path, "utf8").split("\n");
  const good = lines.filter((line) => !filters.some((f) => line.includes(f)));
  if (good.length !== lines.length) {
    console.log(`Removing ${lines.length - good.length} filters from ${path}`);
    writeFileSync(path, good.join("\n").replace(/\n*$/, "") + "\n");
  }
}
