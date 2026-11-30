# backtick_javascript: true

require 'corelib/string/encoding'
require 'corelib/string/encoding/sjis'

# These encodings are required for some ruby specs, but their converters are
# not implemented yet; their existence is often enough, like specs checking if
# a method returns a new string in the same encoding it was originally encoded
# in. CRuby models them as real ASCII-compatible encodings (only UTF-7,
# ISO-2022-JP and the UTF-16/32 wrappers are dummy there), and the flags have
# to match: Encoding#ascii_compatible? answers false for dummies in CRuby, and
# the specs iterate the dummy set expecting that.
::Encoding.register 'CESU-8', inherits: ::Encoding::UTF_8, ascii: true
::Encoding.register 'CP50221', inherits: ::Encoding::UTF_16LE, dummy: true
::Encoding.register 'CP932', inherits: ::Encoding::Shift_JIS, ascii: true
::Encoding.register 'Emacs-Mule', inherits: ::Encoding::UTF_8, ascii: true
::Encoding.register 'EUC_KR', inherits: ::Encoding::UTF_16LE, ascii: true
::Encoding.register 'IBM437', aliases: ['CP437'], inherits: ::Encoding::ASCII_8BIT, ascii: true
::Encoding.register 'IBM720', inherits: ::Encoding::UTF_16LE, ascii: true
::Encoding.register 'IBM775', aliases: ['CP775'], inherits: ::Encoding::ASCII_8BIT, ascii: true
::Encoding.register 'IBM866', inherits: ::Encoding::UTF_16LE, ascii: true
::Encoding.register 'ISO-8859-15', inherits: ::Encoding::UTF_16LE, ascii: true
::Encoding.register 'ISO-8859-16', inherits: ::Encoding::UTF_16LE, ascii: true
::Encoding.register 'ISO-8859-2', inherits: ::Encoding::UTF_16LE, ascii: true
::Encoding.register 'ISO-8859-5', inherits: ::Encoding::UTF_16LE, ascii: true
::Encoding.register 'ISO-8859-9', aliases: ['ISO8859-9'], inherits: ::Encoding::ASCII_8BIT, ascii: true
::Encoding.register 'KOI8_U', inherits: ::Encoding::UTF_16LE, ascii: true
::Encoding.register 'TIS-620', aliases: ['TIS620'], inherits: ::Encoding::ASCII_8BIT, ascii: true
::Encoding.register 'UTF-7', inherits: ::Encoding::UTF_16LE, ascii: true, dummy: true
::Encoding.register 'Windows-1250', aliases: ['WINDOWS-1250'], inherits: ::Encoding::UTF_16LE, ascii: true
::Encoding.register 'Windows-1251', aliases: %w[WINDOWS-1251 CP1251], inherits: ::Encoding::UTF_16LE, ascii: true
::Encoding.register 'Windows-1252', aliases: ['WINDOWS-1252'], inherits: ::Encoding::UTF_16LE, ascii: true
