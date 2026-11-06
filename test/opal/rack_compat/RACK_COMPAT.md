# Rack gem compatibility with this tree

Audited 2026-10-23/25 against this tree's built `exe/ruby` (v3.1.0dev,
JS compiler + runtime loader with `Gem.try_activate`), with the real
rack gem installed (3.2.7, reference checkout v3.2.4). Reproduce with
`test/opal/rack_compat/syntax_check.sh` (compiles every rack lib file
with `./exe/ruby -c`) and `test/opal/rack_compat/probe_rack_runtime.rb`
(runtime surface probes; expects the rack gem installed; `RACKV=x.y.z`
selects the checkout under /tmp/opencode/gems). Re-audited 2026-11-05
after the regexp patches below.

## Verdict

The rack gem needs no vendoring: it transpiles as it is and runs
against this tree's loader. Every one of the 49 lib files compiles
(`exe/ruby -c`) and gem activation (`Gem.try_activate`) finds and
compiles the gem at runtime, so nothing needs bundling into any exe
ahead of time. Compiling is not the same as running, though: regexp
literals using Onigmo-only constructs pass `-c` and fail only where
the RegExp is built (gap 10, now fixed). What blocks the rest are
opal corelib gaps, all of them opal's, not rack's.

## Gaps found

| # | gap | where | blocks |
|---|-----|-------|--------|
| 1 | no `tempfile` feature in stdlib | stdlib | rack/utils (so: utils, query_parser chain, mock, multipart, rewindable_input, many middlewares) - the single biggest blocker - **fixed: `stdlib/tempfile.rb` now in the tree** |
| 2 | no `cgi/escape` feature (this stdlib ships it as `cgi/util`) | stdlib | rack/utils - **fixed: `stdlib/cgi/escape.rb` now in the tree** |
| 3 | `Time.httpdate`/`Time.rfc2822` class methods missing (only instance formatters exist) | stdlib/time.rb | rack/response (Date header) - **fixed: parsers + formatters on the class in stdlib/time.rb** |
| 4 | `Regexp.union` raises TypeError on mixed flags; CRuby combines them per-part | opal/corelib/regexp.rb | rack/request's `trusted_proxies` at load - kills `Rack::Request` (GET/POST/url); also rack/lint IPv6 union - **fixed: union case-folds the ASCII letters of `i` parts into the pattern (the engine has no per-part flags), keeps a shared `i` as a flag, and refuses only what the fold can not keep (non-ASCII case pairs, backreferences); `Regexp.try_convert` came with it** |
| 5 | `String#<<` raises NotImplementedError | opal/corelib (mutable strings unsupported) | Rack::MockResponse body accumulation, ShowExceptions, multipart parser buffering |
| 6 | `StringIO#read(n, buf)` / sysread with out-string buffer unsupported | stdlib/stringio.rb | rack/rewindable_input; rack's multipart parser reads with an out-buffer too |
| 7 | `ERB#result`/`#run` missing (stdlib erb only compiles, no run) | stdlib/erb.rb | rack/show_status, rack/show_exceptions templates |
| 8 | `URI::RFC3986_Parser#make_regexp` missing | stdlib/uri/rfc3986_parser.rb | rack/lint (absolute-form constant) - **fixed: implemented in stdlib/uri/rfc3986_parser.rb** |
| 9 | a require that raises mid-file leaves the feature half-loaded: later requires succeed and the damage resurfaces as far-away NameErrors | runtime loader | observability only, but worth upstream; live example: rack 3.1's mock.rb dies on `cgi/cookie` (no such stdlib feature, cf. gap 2) and later probes see `Rack::MockRequest` uninitialized - or answer success from a block `require` while the constant was never defined |
| 10 | regexp literals are only partially translated at compile time: `opal/runtime/regexp_transpiler.mjs` rewrites `/x`, line-anchored `^`/`$` and `/m`, but `\g<name>` subexpression calls, possessive quantifiers (`++`), `{,n}` repeat ranges, `\0NN` octal escapes and hyphenated group names reach JavaScript untouched and die when the RegExp is built, at load of the defining file; the tree documents the constraint (GEMS.md §6.1, stdlib uri's header, whose patterns were hand-copied into JS form around it) and only stdlib gets that treatment, not gem code; AGENTS.md records a sibling literal bug (`'\)'` under `/u` kills addressable) | compiler / corelib regexp | rack/lint outright: its HOST_PATTERN/URI_ISH literals use all of these; any gem regex with them; `-c` syntax checks do not catch it - **fixed: the transpiler now rewrites `\0NN` to `\xHH`, `{,n}` to `{0,n}`, possessives to their assertion form (`C*+` ≡ `C*(?!C)` etc.), `\g<name>` to a name-stripped inlined copy of the group, hyphenated group names to underscores, and second uses of one group name to fresh names (`name_<n>`, since JS demands unique names and Onigmo does not). `{n,m}+` stays an honest engine error (no assertion equivalent); atomic `(?>X)` is not rewritten yet.** |

Two related fixes came out of the same work: the interpolation
assembler (`Opal.regexp` in opal/runtime/regexp.rb) groups each
interpolated regexp part as `(?:...)` in the engine pattern *and* in
the shown source, which is what CRuby's `(?flags:...)` to_s wrapper
does - rack's `/\A127#{ipv4_octet}{3}\z/` needs the quantifier scope
to survive re-embedding through `Regexp#source`. And `Regexp#names`/
`#named_captures` now count ALL capture groups when numbering named
ones (an unnamed group around a named one shifted every index: rack's
AUTHORITY `match[:port]` read `:8080`), read hyphenated names, and
treat repeated names like Onigmo (the group of that name that
captured, last wins). `MatchData#named_captures` follows.

Gaps 5 and 6 are Opal's long-standing mutable-string position, not
specific to this tree.

## What works today

With gaps 1-4 and 8 and 10 fixed in the tree, the probe runs 39/45 on
rack 3.2.7 (green: everything Request-dependent - GET/
POST/url/trusted_proxies, `Rack::Lint pass` on a good app, Lint
itself, Deflater's accept_encoding, Events, Mock basics minus the
`<<` case). Green throughout (probe plus the hand-checks from the
original audit, incl. MediaType/MIME/URLMap/Builder/Sendfile/
Static/Directory): Utils (escape/parse/build/query), Headers,
QueryParser, Builder (`use`/`map`/`run`, config.ru eval), URLMap,
Cascade, Head, Lock, Runtime, CommonLogger, Config, ConditionalGet,
MethodOverride, Response (write/finish), Auth::Basic
(`unpack1('m')` works), TempfileReaper, and Set/uri/time/digest/zlib/
strscan/forwardable/fileutils/erb-parse all present and working
underneath.

The remaining probe failures map onto the still-open gaps and three
stale-expectation notes:

- `String#<<` (gap 5): Rack::MockRequest full, ShowExceptions.
- out-buffer reads (gap 6): RewindableInput, Multipart.parse, and
  uploaded file temp (its `String#rstrip!` variant of gap 5 too).
- `ERB#result` (gap 7): ShowStatus.
- gap 9 (`rack/mock_response` requires `cgi/cookie`, not in this
  stdlib - the gap 2 sibling) rides rack 3.0.9.1 and 3.1.10 alike:
  the LoadError leaves `rack/mock` half-loaded, and every later
  MockRequest use NameErrors far from its cause - those trees score
  31/45. rack 3.2.7 is the version whose mock chain has no
  `cgi/cookie`.
- The probe now expects rack 3.x behavior where rack changed: 200
  without content-type passes Lint on 3.2 (the check moved to the
  protocol handler - CRuby agrees), Events fires `on_commit` (not
  `on_finish`, which runs on body close a real handler does - CRuby
  answers the same), and multipart uploads read back through `POST`
  (`FILES` is the rack 2 API 3.x removed).

`test/opal/rack_handler_smoke.rb` runs the Up handler's HTTP phase
inside `Rack::Lint` as soon as Lint loads (it does now): GET/404/
websocket pass; POST/PUT fail one new rung down - rack 3.2's Lint
requires `rack.input` to be ASCII-8BIT (BINARY), and the handler
builds it as a UTF-8 StringIO. That encoding tag on the handler's
input, plus gaps 5-7, are what's left between here and a fully
Lint-green handler.

## Patches still proposed for the tree

1. `stdlib/cgi/cookie.rb` (gap 2's sibling): rack 3.1's mock chain
   needs it; until then gap 9 makes that half-load silently.
2. gaps 5-7 at whatever depth the mutable-string position allows:
   MockResponse accumulation, the out-buffer readers, ERB#result.
3. the Up handler's `rack.input` as an ASCII-8BIT StringIO (rack 3.2
   Lint rule) - one line in the handler.
4. atomic `(?>X)` groups in the transpiler (the remaining Onigmo
   construct in rack's own regexes is the class-intersection
   `[[:graph:]&&[^...]]`, also unrewritten); `Regexp.union`'s fold
   bails to the old TypeError on non-ASCII case pairs, which is the
   honest answer until something can fold Unicode.
