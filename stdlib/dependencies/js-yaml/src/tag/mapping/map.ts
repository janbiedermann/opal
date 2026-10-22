import { defineMappingTag } from '../../tag.ts'
import { isPlainObject } from '../../common/object.ts'
import { RUBY, rubyHash, rubyHashPut, rubyHashGet } from '../../common/ruby.ts'

/**
 * This is the default mapping implementation. It uses `{}` objects and has only
 * partial functionality due to language limitations. This choice was made
 * because users expect to get JavaScript objects, and it was left unchanged to
 * avoid too many breaking changes in the v5 release.
 *
 * Side effects:
 *
 * - `Object.hasOwn()` checks or `for...of` loops are required for safe use (to
 *   avoid falling through to prototypes).
 * - Only scalar string keys are supported properly.
 * - Other scalar keys, such as `null` and numbers, are converted to strings.
 *   This is historical behaviour, and it can cause side effects such as
 *   problems with `!!merge`.
 *
 * Note that non-string scalar keys may be deprecated in future versions.
 *
 * Ideally, use {@link realMapTag} instead.
 *
 * @category Tags
 */
const mapTag = defineMappingTag('tag:yaml.org,2002:map', {
  // Under Opal (stdlib/yaml.rb) the container is an `Opal.Hash` instance:
  // Opal's Hash is a Map subclass, so the loaded document is a Ruby Hash with
  // no conversion pass over it. On a plain JavaScript host this is still `{}`.
  create: (): Record<string, unknown> | Map<unknown, unknown> =>
    RUBY !== null ? rubyHash() : {},
  identify: isPlainObject,
  // Dump side: wrap the plain object into the canonical `Map` form the writer
  // walks. Shallow — keys/values stay references to the originals.
  represent: (o: Record<string, unknown>) => {
    const map = new Map<string, unknown>()
    for (const key of Object.keys(o)) map.set(key, o[key])
    return map
  },
  addPair: (container, key, value) => {
    // The Map branch covers both the Ruby Hash and the realMapTag form: any
    // key type is data there, no normalization, no prototype to fall through.
    if (container instanceof Map) {
      if (RUBY !== null) rubyHashPut(container, key, value)
      else container.set(key, value)
      return ''
    }

    if (key !== null && typeof key === 'object') {
      return 'object-based map does not support complex keys'
    }
    const normalizedKey = String(key)
    if (normalizedKey === '__proto__') {
      // Define as an own data property so a literal `__proto__` key stays data
      // and never invokes the prototype setter.
      Object.defineProperty(container, normalizedKey, {
        value, enumerable: true, configurable: true, writable: true
      })
    } else {
      container[normalizedKey] = value
    }
    return ''
  },
  // hasOwn, not `in`: a plain object inherits `toString` and friends.
  has: (container, key) => {
    if (container instanceof Map) {
      if (RUBY !== null) return rubyHashGet(container, key) !== undefined
      return container.has(key)
    }
    if (key !== null && typeof key === 'object') return false
    return Object.prototype.hasOwnProperty.call(container, String(key))
  },
  keys: (container) => container instanceof Map ? container.keys() : Object.keys(container),
  get: (container, key) => {
    if (container instanceof Map) {
      if (RUBY !== null) return rubyHashGet(container, key)
      return container.has(key) ? container.get(key) : null
    }
    const normalizedKey = String(key)
    // key is from `keys()` only. Strong check is not needed, but leave for sure.
    if (!Object.prototype.hasOwnProperty.call(container, normalizedKey)) return null
    return container[normalizedKey]
  }
})

export { mapTag, isPlainObject }
