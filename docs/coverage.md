# Code coverage

Opal measures line coverage of the code it runs: the compiler instruments
every statement line, the runtime counts executions, and the standard
library exposes the plain-Ruby `Coverage` module on top. Everything runs in
the same process, on Node.js and in the browsers - no profiler, no attached
debugger.

## The Ruby API

`Coverage` is the CRuby module, so a program written against it works
unchanged:

```ruby
require "coverage"

Coverage.start
require "./my_code"
MyClass.new.run
result = Coverage.result
# => {"/path/to/my_code.rb" => [nil, 1, 2, nil, 0, ...]}
```

The array has one entry per line of the file:

- `nil` - the line holds no statement (a blank line, `end`, a comment),
- `0` - the line has a statement that never ran,
- `N` - the line's statement ran `N` times.

`Coverage.start` may name what to measure (`:lines` is the only measure
and `eval:` the only switch - asking for `:branches` or `:methods` raises
`ArgumentError`, and `Coverage.supported?` answers `false` for them;
`eval: true` measures strings that `eval`, `instance_eval`, `module_eval`
and `class_eval` compile, folded into the array of the file their file
argument names, and the keyword form switches the result over to
`{lines: [...]}` hashes). Calling it again while
a measurement is running raises. `Coverage.result` stops the measurement
and answers the counts; `Coverage.peek_result` answers them without
stopping, and `Coverage.running?` tells whether one is running. A second
`Coverage.start` after a `result` begins a fresh session: every file starts
from zero again (pass `merge: true` to `result`/`peek_result` to add the
counts to the previous session's instead).

## Compiling with coverage

Counting is decided at compile time: the counters are compiled in. The
`drill` and `opal` commands take a `--coverage` flag that instruments
*every file the program loads*, including the ones it requires at run time:

```console
$ node exe/drill --coverage measure.rb
```

Only lines actually reached are counted - but only files *loaded while
coverage runs* are tracked at all. A file required before `Coverage.start`
is never measured, and `Coverage.result` answers nothing until
`Coverage.start` has run.

The same flag reaches `ruby` through the environment: run a program under
`exe/ruby` with `OPAL_COVERAGE=1` and its whole load is instrumented. When
`OPAL_COVERAGE_OUTPUT` names a directory, each instrumented process also
writes its counters out to a `dump-<pid>.json` file there when it exits,
which is what the suite measurement below reads.

## Measuring the test suite

`npm test -- --coverage` runs the test matrix instrumented. Every process
involved dumps its counters into `tmp/coverage/current/`:

```console
$ npm test -- --coverage mspec_ruby
```

`npm run coverage` runs the whole measurable suite set (mspec_opal,
mspec_ruby, minitest_cruby, minitest_node) with a pinned seed and prints
the percentage table:

```console
$ npm run coverage                 # the current checkout
$ npm run coverage -- v1.0.0       # compared against a ref
```

With a ref, the task checks that ref out, runs the same suites at the same
seed into `tmp/coverage/previous/`, and compares (the working tree must be
clean, as with `npm run codesize -- <ref>`). The machine-readable result of
each side lands in `tmp/coverage/<side>/report.json`.

## Reading the table

```
   corelib:   90.35% (6527/7224) -> 90.40% (6532/7226)  (+0.05 pp)
   runtime:   97.14% (68/70) -> 97.14% (68/70)  (+0.00 pp)
    stdlib:   62.66% (17638/28150) -> 62.70% (17660/28166)  (+0.04 pp)
      spec:   81.04% (91132/112453) -> 81.04% (91132/112453)  (+0.00 pp)
```

- a percentage is *covered statement lines / registered statement lines*
  (C0 line coverage: a line counts once its counter is non-zero), summed
  over the files of the group;
- the groups are repository paths: `opal/corelib/`, `opal/runtime/`,
  `stdlib/` and `lib/` are the **measured** tree;
- `spec/`, `test/`, `examples/` and `benchmark/` run and are reported for
  context, but never gate - they are the measuring stick, not the measured;
- the CI job (`npm run coverage`, run against the pull request's base)
  **fails when any measured group's percentage is lower than the base's**,
  and lists the ten files that lost the most covered lines - a line that
  stopped being covered means a removed or filtered spec, or code that
  stopped being exercised.

## Limitations

- Line/statement granularity only: `:branches` and `:methods` answer
  `supported? == false` (the `eval:` switch has no reporting of its own -
  an eval'd string's lines fold into the file it names), and
  `Coverage::OneLineMode` and `line_stub` are not implemented.
- Several statements sharing one line (a modifier `if`, a one-line `def`,
  `a; b`) share that line's counter.
- Files loaded before `Coverage.start` are not tracked, including parts of
  the coverage specs themselves; the dedicated `library/coverage` job runs
  instrumented for that reason (see `spec/filters` and the test task).
- The JavaScript runtime helpers under `opal/runtime/` are not instrumented
  (the `runtime` group only measures the Ruby files there); the toolchain's
  own `lib/` measures nothing until the exes can be built with coverage.
- A file's counts key on its real source path (the same file reached by two
  require spellings is counted once).
