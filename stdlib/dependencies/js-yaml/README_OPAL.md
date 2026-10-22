# js-yaml, as vendored for Opal

Checked out from <https://github.com/nodeca/js-yaml> at tag **5.5.0**
(commit `cb62b2dbbaa0b3e7379d83a5d69d8d52d21b6efb`), then modified so that
its loaded documents are Ruby values when it runs under Opal. The
`stdlib/yaml.rb` library requires the built `dist/js-yaml.mjs` (the
unminified ESM - the CLI minifies only when asked) and reads it through
the `Opal.esm["dependencies/js-yaml/dist/js-yaml"]` registry the builder
links. It replaced the old vendored `stdlib/js-yaml-3-6-1.js` UMD bundle.

Every change feature-detects `globalThis.Opal` and answers the upstream
JavaScript behavior when Opal is absent, so the unmodified upstream test
suite still exercises the plain-JS paths (`npm run build && node --test
"test/core/**/*.test.mjs"`: 317 pass). The fork is rebuilt with
`npm install && npm run build`; `dist/` is what Opal consumes, `src/` is
where the changes live.

## Changes

- `src/common/ruby.ts` (new): the Opal dialect shim all the hooks below
  go through. It resolves the `Opal` global once (`RUBY`) and provides
  `rubyHash`, `rubyHashPut`, `rubyHashGet`, `rubyNil` and `rubyException`.

- `src/tag/mapping/map.ts`: under Opal the mapping container is
  `new Map()`. Under Opal 2 a plain Map already *is* a Ruby Hash:
  `class Hash < \`Map\`` leaves `Hash.prototype === Map.prototype`, with
  every corelib Hash method and the `$$is_hash` marker on it - corelib
  itself returns bare `new Map()`s from Hash methods. Do not construct
  through the Opal class: `Opal.Hash.prototype` is the auto-created
  Function artifact (the class keeps its real shape in `$$prototype`),
  so `Reflect.construct(Map, [], Opal.Hash)` lands on that dead proto -
  no Map methods, no Hash methods, not `instanceof Map`.
  `addPair`/`has`/`get` route through `Opal.hash_put`/`Opal.hash_get`
  under Opal: corelib's key model stores object keys - a Ruby `nil` from
  `~:`, or a complex `? [a, b]` key - in a side `$$keys` map that Hash#[]
  consults, so raw `Map.set` keys would show in `inspect` yet be
  unreadable. Primitive keys still hit the plain Map fast path, so
  ordinary documents pay nothing.

- `src/tag/scalar/null_core.ts`, `null_json.ts`, `null_yaml11.ts`: the
  null resolvers answer `Opal.nil` instead of JavaScript `null`. A raw
  null inside a Ruby Hash answers truthy and crashes on its first method
  call.

- `src/common/exception.ts`: the `YAMLException` constructor returns a
  Ruby `YAML::SyntaxError` instance (the class defined by
  `stdlib/yaml.rb`, looked up lazily) carrying the same formatted
  message with line/column and source snippet, under Opal. Every throw
  site of the library - parser, constructor, `load` - goes through this
  constructor, and a bare JavaScript error escapes every Ruby `rescue`,
  so one hook covers all of them. When Opal is absent or the YAML
  library has not been loaded, the upstream class is used unchanged.

The schema itself is not forked: `CORE_SCHEMA` keeps upstream's tag set.
`stdlib/yaml.rb` adds the `!!merge` tag (`<<` keys) that Ruby's YAML has
always folded but js-yaml 5 left out of the core schema, and answers nil
for blank or comment-only documents, for which js-yaml 5 raises
"expected a document, but the input is empty".

## Result under Opal

`YAML.load` answers nested Ruby Hashes/Arrays directly, with no
conversion pass: `~` values and `~:`/`null:` keys are `nil` (two null
keys in one mapping are a duplicate-key error, as in Psych), integer
keys stay Integers, and malformed input raises a rescuable
`YAML::SyntaxError`. Against the old js-yaml 3.6.1 plus `native.rb`
conversion path this is roughly 35% faster on a 160 kB document
(7.7 ms to 5.0 ms per load).

Opal-side specs: `spec/opal/stdlib/yaml/` in the Opal repository.
