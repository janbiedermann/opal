# Corelib benchmarks

One file per corelib class family; each times one call of every method
the family implements in `opal/corelib`, across a few receiver groups
(small ints/bignums/floats/complex/rationals, ASCII/Japanese/... strings,
...) and prints `method ns` tables. Run one with:

    node exe/drill benchmark/corelib/hash-performance.rb

`METHODS=name1,name2` narrows any bench to those cases; `SIZES=` (array,
hash) and `LENGTHS=` (string) narrow the grids. `node tasks/performance.mjs`
runs every `*-performance.rb` here (with a ref argument it compares two
checkouts the same way).

| file | classes |
| --- | --- |
| array-performance.rb | Array (its Enumerable methods measured here) |
| hash-performance.rb | Hash (its Enumerable methods measured here) |
| string-performance.rb | String |
| numeric-performance.rb | Numeric/Integer/Float (+Complex/Rational receivers) |
| object-performance.rb | Object/BasicObject/Kernel/NilClass/Boolean |
| comparable-performance.rb | Comparable (through an including class) |
| module-class-performance.rb | Module, Class |
| proc-method-performance.rb | Proc, Method, UnboundMethod |
| range-performance.rb | Range |
| regexp-performance.rb | Regexp, MatchData |
| struct-performance.rb | Struct (positional and keyword_init) |
| set-performance.rb | Set |
| time-performance.rb | Time |
| random-performance.rb | Random |
| math-performance.rb | Math |
| marshal-performance.rb | Marshal.dump/load/restore per payload shape |
| enumerator-performance.rb | Enumerator, Enumerator::Lazy chains |
| file-performance.rb | File, FileTest, Dir, Process, ENV |

Not benchmarked, deliberately:

* methods whose body is `raise NotImplementedError`
  (`corelib/unsupported.rb`: the mutable String methods, `Enumerator#feed`)
  - there is no implementation to measure;
* methods missing at runtime: `Set#&`/`Set#^`/`intersection`/`xor`,
  `Random#urlsafe_base64` (broken in `random/formatter.rb`), the
  `Process.clock_getres`/`getpgid`/`getrlimit` family (no node platform
  call) - those answer `n/a` or are not listed at all;
* destructive system calls (`File.unlink`, `Dir.mkdir`, the mutating ENV
  methods like `clear`/`reject!`, `Process.kill`, `chdir`...) - a bench
  that loops must not change the machine;
* `IO` instances (fd-based read/write), `ARGF`, `Binding`, `TracePoint`,
  `ObjectSpace`: not per-call benchable;
* `Enumerable` and `Comparable` methods on Range/Set/Struct/Enumerator
  receivers: the same code already measured on Array/Hash.

Coverage is audited against the runtime's own inventory: the
`instance_methods`/`singleton_methods` of each class, minus the
`unsupported.rb` stub list, minus methods owned by `Enumerable`/
`Comparable` where another file measures them; the file headers list
each remaining exemption (hooks, loader, I/O, process control) with its
reason.
