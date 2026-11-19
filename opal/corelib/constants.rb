# backtick_javascript: true
require 'corelib/version.mjs'
::RUBY_PLATFORM       = `Opal.platform.ruby_platform`
::RUBY_ENGINE         = 'opal'
::RUBY_VERSION        = '4.0.0'
# The single source of the version is opal/corelib/version.mjs.
::RUBY_ENGINE_VERSION = `Opal.esm["corelib/version"].OPAL_VERSION`
::RUBY_RELEASE_DATE   = '2026-10-23'
::RUBY_PATCHLEVEL     = 0
::RUBY_REVISION       = '0'
::RUBY_COPYRIGHT      = 'opal - Copyright (C) 2011-2023 Adam Beynon and the Opal contributors'
::RUBY_DESCRIPTION    = "opal #{::RUBY_ENGINE_VERSION} (#{::RUBY_RELEASE_DATE} revision #{::RUBY_REVISION})"

# Ruby 4.0's namespace for the interpreter's own constants. The constants are
# the very objects the global names hold, as in CRuby. (Ruby::Box, the other
# member, is not implemented.)
module ::Ruby
  VERSION        = ::RUBY_VERSION
  PATCHLEVEL     = ::RUBY_PATCHLEVEL
  COPYRIGHT      = ::RUBY_COPYRIGHT
  DESCRIPTION    = ::RUBY_DESCRIPTION
  ENGINE         = ::RUBY_ENGINE
  ENGINE_VERSION = ::RUBY_ENGINE_VERSION
  PLATFORM       = ::RUBY_PLATFORM
  RELEASE_DATE   = ::RUBY_RELEASE_DATE
  REVISION       = ::RUBY_REVISION
end
