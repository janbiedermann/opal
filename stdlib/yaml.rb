# backtick_javascript: true

require 'dependencies/js-yaml/dist/js-yaml.mjs'

module YAML
  `const __yaml__ = Opal.esm["dependencies/js-yaml/dist/js-yaml"]`

  # CORE_SCHEMA plus the `<<` merge key, which Ruby's YAML has always
  # understood and js-yaml 5 left out of its core schema.
  `const __schema__ = __yaml__.CORE_SCHEMA.withTags(__yaml__.mergeTag)`

  class Error < ::StandardError
  end

  # Raised for malformed YAML: the vendored js-yaml throws this Ruby class
  # from its YAMLException constructor, so `rescue YAML::SyntaxError` works.
  class SyntaxError < Error
  end

  def self.load_path(path)
    load(File.read(path))
  end

  def self.load(data)
    # js-yaml 5 raises "expected a document, but the input is empty" for
    # blank or comment-only input; Ruby answers nil for no content.
    return nil if data.match?(/\A(?:\s+|#[^\n]*\n?)*\z/)
    `__yaml__.load(#{data}, { schema: __schema__ })`
  end
end
