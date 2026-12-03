# Opal for VS Code - third-party notices

The extension is MIT licensed (see `LICENSE`). Its `vendor/` payload - the seven
`exe/*` toolchain bundles plus the Test Explorer's minitest tree - is built from
this repository, which embeds the third-party code below. Nothing here changes
the extension's MIT license; these are the upstream notices that travel with the
redistributed bundles.

## Ruby code vendored into the runtime

| what | where | license |
|---|---|---|
| minitest 5.5.1 (the Test Explorer's runner, `vendor/minitest/`) | `vendored-minitest/` | MIT, Copyright (c) Ryan Davis, seattle.rb - full text in `vendored-minitest/LICENSE` |
| IRB 1.18 and the ported Reline surface (the REPL bundle) | `stdlib/irb/`, `stdlib/reline.rb` | MIT (Ruby's IRB, © Keiju Ishitsuka and the IRB contributors) |
| bignumber.js 2.1.4 (`BigDecimal`'s arithmetic, spliced into the runtime) | `stdlib/bigdecimal/bignumber.js.rb` | MIT, Copyright (c) 2012 Michael Mclaughlin - full text in `stdlib/bigdecimal/LICENSE.md` |
| seedrandom (the MT/`Random` seeding seam) | `opal/corelib/random/seedrandom.js.rb` | MIT, Copyright 2019 David Bau - text embedded in the file |
| js-yaml 5.5.0 fork (the `YAML` stdlib) | `stdlib/dependencies/js-yaml/` | MIT, Copyright (C) 2011-2015 Vitaly Puzrin |

## JavaScript linked into the bundles

| what | license |
|---|---|
| acorn (the x-string JavaScript gate of the language server) | MIT, © 2012-2022 by various contributors |
| terser (the `--minify` / bundle minification step) | BSD-2-Clause, © 2012-2018 Mihai Bazon |
| source-map and the `@jridgewell/*` source-map stack (`-P`, `-c` maps) | BSD-3-Clause, © 2009-2011 Mozilla Foundation and contributors / MIT, © Justin Ridgewell |
| source-map-support and buffer-from (mapped backtraces in node runs) | MIT, © 2014 Evan Wallace / © 2016, 2018 Linus Unnebäck |
| ws (the `net/http/server` WebSocket backend) | MIT, © 2011 Einar Otto Stangvik, © 2013 Arnout Kazemier and contributors, © 2016 Luigi Pinca and contributors |
| chrome-remote-interface (the Chrome runner) | MIT, © 2026 Andrea Cardaci |
| commander (a terser dependency) | MIT, © 2011 TJ Holowaychuk |

The full license texts are the `LICENSE` files in `stdlib/dependencies/` and
`lib/opal/dependencies/node_modules/` of the source repository
(<https://github.com/opal/opal>), and in the two files named above.

## Opal logo

The extension's icon (`images/icon.png`) is the Opal logo by Elia Schito - the
same image the project's README shows. It is not the extension's own artwork;
see `images/README.md`.

## Telemetry

None. The extension gathers no usage data and phones home on its own; the only
network access is the one the user starts (a gem source, or the consented
nodejs.org download).
