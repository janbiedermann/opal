#!/usr/bin/env node
// The packaged CLI - parse Ruby source, print a JSON envelope. See ../cli.mjs
// for usage; it mirrors what exe/potch runs in the Opal checkout.
//
// This file is written for the *package* layout: tasks/parser/package.mjs
// copies npm/bin/ to the package's bin/, so "../cli.mjs" below resolves there.
// In the checkout the file sits one level deeper, and nothing runs it - the
// checkout runs exe/potch.
//
// The shebang stays here rather than in cli.mjs: that file is linked into Opal's
// own exe bundles, where a leading shebang lands inside a module body.
// (Node's on-disk cache of compiled modules, as in the other exe/* entries)
process.getBuiltinModule?.("node:module").enableCompileCache?.();

import("../cli.mjs");
