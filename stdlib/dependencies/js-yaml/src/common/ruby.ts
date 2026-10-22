// Opal support for this js-yaml fork (vendored in stdlib/dependencies, loaded
// through stdlib/yaml.rb). A plain JavaScript host (node, browser) has no
// `Opal` global and every helper here answers the upstream behaviour instead,
// so the unmodified js-yaml test suite still exercises the plain-JS paths.
//
// - Mappings are built as `Opal.Hash` instances (Opal's Hash is a Map
//   subclass), so a loaded document is a real Ruby Hash without needing any
//   conversion pass over the result.
// - Null scalars resolve to Ruby nil, not JavaScript null: a null inside a
//   Ruby Hash would answer truthy and crash on its first method call.
// - YAMLException throws the Ruby `YAML::SyntaxError` (defined by
//   stdlib/yaml.rb): Opal's `rescue` only answers to Opal exception classes, a
//   bare JavaScript error escapes every one of them.

const Opal = (globalThis as any).Opal

const RUBY = Opal !== undefined && Opal.nil !== undefined && Opal.Hash !== undefined ? Opal : null

// A fresh empty Ruby Hash. Opal's Hash subclasses JavaScript Map natively, so
// Hash.prototype IS Map.prototype and every corelib Hash method (and the
// $$is_hash marker) lives on Map.prototype: a plain `new Map()` already is a
// Ruby Hash — this is what corelib itself returns from Hash methods. Do not
// construct through the Opal class: Opal.Hash.prototype is the unrelated
// auto-created Function artifact (the class keeps its real shape in
// $$prototype), so Reflect.construct(Map, [], Opal.Hash) lands on that dead
// object — no Map methods, no Hash methods, not instanceof Map.
function rubyHash (): Map<unknown, unknown> {
  return new Map()
}

// Pair storage through Opal's public hash seam, not raw Map.set: corelib's
// key model stores primitives (string/number/boolean) directly but registers
// object keys — a Ruby nil, or a complex `? [a, b]` key — in a side `$$keys`
// map that Hash#[] consults, so raw Map.set keys would be visible in `inspect`
// yet unreadable through `h[kind]`. hash_put/hash_get answer plain Map
// operations for primitives, so ordinary documents pay nothing.
function rubyHashPut (hash: Map<unknown, unknown>, key: unknown, value: unknown): void {
  ;(RUBY as any).hash_put(hash, key, value)
}

function rubyHashGet (hash: Map<unknown, unknown>, key: unknown): unknown {
  return (RUBY as any).hash_get(hash, key)
}

function rubyNil (): unknown {
  return RUBY !== null ? RUBY.nil : null
}

// The Ruby exception to throw in place of a YAMLException. Resolved lazily:
// importing this module never needs the YAML library, and an Opal program that
// never loads stdlib/yaml.rb keeps the upstream JavaScript exception.
function rubyException (message: string): unknown | null {
  if (RUBY === null) return null

  const YAML = (RUBY as any).YAML
  const klass = YAML !== undefined ? YAML.SyntaxError : undefined

  if (klass !== undefined && typeof klass.$new === 'function') return klass.$new(message)

  return null
}

export { RUBY, rubyHash, rubyHashPut, rubyHashGet, rubyNil, rubyException }
