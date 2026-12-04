// Ported from src/regexp.c (Prism 2.1: encoding validation moved from
// prism.c into this file, and the pattern walk now tracks the escape and
// literal encoding state - has_hex_escape/has_unicode_escape/property
// escapes/non-ASCII literals - that the validation needs).
// Pointers into the scanned buffer are numeric offsets; `parser.source` here
// is a plain JS string held on the regexp parser object (the scanned source
// is caller-provided and not necessarily the main parser source).
//
// UNI-BUILD: C's encoding_changed is never set in this build (single
// encoding, no encoding-change callback fires), so the invalid-multibyte
// machinery (pm_regexp_parse_invalid_multibyte and the single-byte-encoding
// arms of the item default case) is dead and dropped; the
// has_invalid_multibyte field stays (false) because the validation entry
// consults it first. The encoding-equality tests of the validation -
// `parser->encoding == PM_ENCODING_US_ASCII_ENTRY`,
// `parser->encoding != modifier_encoding`,
// `parser->encoding != PM_ENCODING_UTF_8_ENTRY` - are hand-compiled for the
// emulated UTF-8 source encoding exactly like parser_part2's
// parse_and_validate_regular_expression_encoding did: the source is never
// US-ASCII (its per-byte literal errors never fire), and it differs from
// every modifier encoding except 'u'.

import { pm_encoding_utf_8_char_width, PM_ENCODING_UTF_8_ENTRY } from "./encoding.mjs";
import { PM_REGULAR_EXPRESSION_FLAGS_EXTENDED, PM_REGULAR_EXPRESSION_FLAGS_ASCII_8BIT, PM_REGULAR_EXPRESSION_FLAGS_UTF_8, PM_REGULAR_EXPRESSION_FLAGS_EUC_JP, PM_REGULAR_EXPRESSION_FLAGS_WINDOWS_31J, PM_REGULAR_EXPRESSION_FLAGS_FORCED_UTF8_ENCODING, PM_REGULAR_EXPRESSION_FLAGS_FORCED_US_ASCII_ENCODING, PM_NODE_FLAG_P } from "./ast.mjs";
import { PM_ERR_ESCAPE_INVALID_UNICODE_LIST, PM_ERR_INVALID_MULTIBYTE_ESCAPE, PM_ERR_REGEXP_ENCODING_OPTION_MISMATCH, PM_ERR_REGEXP_ESCAPED_NON_ASCII_IN_UTF8, PM_ERR_REGEXP_INCOMPAT_CHAR_ENCODING, PM_ERR_REGEXP_INVALID_CHAR_PROPERTY, PM_ERR_REGEXP_INVALID_UNICODE_RANGE, PM_ERR_REGEXP_NON_ESCAPED_MBC, PM_ERR_REGEXP_PARSE_ERROR, PM_ERR_REGEXP_UTF8_CHAR_NON_UTF8_REGEXP, pm_diagnostic_list_append_format } from "./diagnostic.mjs";

// UNI-BUILD: C copies Onigmo's own limit here (a count of parse-depth
// units, checked against a C-stack-based recursion). This grammar's
// mutual recursion (parse_group -> parse_expression -> parse_item ->
// parse_group -> ...) costs several JS stack frames per depth unit, and
// JS's own call stack is much shallower than the C limit this constant
// was designed for - empirically, `node cmd.js` starts throwing
// `RangeError: Maximum call stack size exceeded` (from the *uncounted*
// recursion inside pm_regexp_parse_group, before this check even runs)
// somewhere around 2100-2250 nested groups. 1000 leaves a comfortable
// margin below that while staying far above any depth a real regex would
// ever legitimately nest to.
const PM_REGEXP_PARSE_DEPTH_MAX = 1000;

// enum { PM_REGEXP_RANGE_QUANTIFIER_STATE_START, ... }
export const PM_REGEXP_RANGE_QUANTIFIER_STATE_START = 0;
export const PM_REGEXP_RANGE_QUANTIFIER_STATE_MINIMUM = 1;
export const PM_REGEXP_RANGE_QUANTIFIER_STATE_MAXIMUM = 2;
export const PM_REGEXP_RANGE_QUANTIFIER_STATE_COMMA = 3;

// typedef enum { PM_REGEXP_OPTION_STATE_INVALID, ... } pm_regexp_option_state_t;
export const PM_REGEXP_OPTION_STATE_INVALID = 0;
export const PM_REGEXP_OPTION_STATE_TOGGLEABLE = 1;
export const PM_REGEXP_OPTION_STATE_ADDABLE = 2;
export const PM_REGEXP_OPTION_STATE_ADDED = 3;
export const PM_REGEXP_OPTION_STATE_REMOVED = 4;

export const PRISM_REGEXP_OPTION_STATE_SLOT_MINIMUM = "a".charCodeAt(0);
export const PRISM_REGEXP_OPTION_STATE_SLOT_MAXIMUM = "x".charCodeAt(0);
export const PRISM_REGEXP_OPTION_STATE_SLOTS =
    PRISM_REGEXP_OPTION_STATE_SLOT_MAXIMUM - PRISM_REGEXP_OPTION_STATE_SLOT_MINIMUM + 1;

// Append a syntax error to the parser. When the scanned source aliases
// parser.source (C's `shared` strings), the offsets are exact source
// offsets plus the view's base; otherwise the whole regexp node is blamed.
function pm_regexp_parse_error(parser, start, end, message) {
    if (parser.shared) {
        pm_diagnostic_list_append_format(parser.parser.error_list, start + parser.base, end + parser.base, PM_ERR_REGEXP_PARSE_ERROR, message);
    } else {
        pm_diagnostic_list_append_format(parser.parser.error_list, parser.node_start, parser.node_end, PM_ERR_REGEXP_PARSE_ERROR, message);
    }
}

// The C macro of the same name: same location logic, formatted diagnostic.
function pm_regexp_parse_error_format(parser, start, end, diag_id, ...args) {
    if (parser.shared) {
        pm_diagnostic_list_append_format(parser.parser.error_list, start + parser.base, end + parser.base, diag_id, ...args);
    } else {
        pm_diagnostic_list_append_format(parser.parser.error_list, parser.node_start, parser.node_end, diag_id, ...args);
    }
}

// C's PM_REGEXP_ENCODING_ERROR macro: an encoding validation error is
// always reported on the whole regexp node.
function pm_regexp_encoding_error(parser, diag_id, ...args) {
    pm_diagnostic_list_append_format(parser.parser.error_list, parser.node_start, parser.node_end, diag_id, ...args);
}

// This appends a new string to the list of named captures. This function
// assumes the caller has already checked the validity of the name callback.
function pm_regexp_parser_named_capture(parser, start, end) {
    parser.name_callback(start, end, parser.name_data);
}

// Returns true if the next character is the end of the source.
function pm_regexp_char_is_eof(parser) {
    return parser.cursor >= parser.end;
}

// Optionally accept a char and consume it if it exists.
function pm_regexp_char_accept(parser, char) {
    if (!pm_regexp_char_is_eof(parser) && parser.source[parser.cursor] === char) {
        parser.cursor++;
        return true;
    }
    return false;
}

// Expect a character to be present and consume it. Identical to accept in the
// C original (both consume on match; the caller pairs expect with an error).
const pm_regexp_char_expect = pm_regexp_char_accept;

// This advances the current token to the next instance of the given character.
function pm_regexp_char_find(parser, char) {
    if (pm_regexp_char_is_eof(parser)) {
        return false;
    }

    const raw_end = parser.source.indexOf(char, parser.cursor);
    const search_limit = parser.end;
    const end = (raw_end !== -1 && raw_end < search_limit) ? raw_end : -1;
    if (end === -1) {
        return false;
    }

    parser.cursor = end + 1;
    return true;
}

// Mark a group boundary in the hex escape byte buffer. When consecutive hex
// escape bytes >= 0x80 are followed by a non-hex-escape, this appends a 0x00
// sentinel to separate the groups for later multibyte validation.
function pm_regexp_hex_group_boundary(parser) {
    if (parser.hex_group_active) {
        parser.hex_escape_buffer.push(0x00);
        parser.hex_group_active = false;
    }
}

// Track a hex escape byte value >= 0x80 for multibyte validation.
function pm_regexp_track_hex_escape(parser, byte) {
    if (byte >= 0x80) {
        parser.hex_escape_buffer.push(byte);
        parser.hex_group_active = true;
        parser.has_hex_escape = true;

        parser.explicit_encoding = parser.encoding;
        parser.last_escape_was_unicode = false;
    } else {
        pm_regexp_hex_group_boundary(parser);
    }
}

// Parse a hex digit character and return its value, or -1 if not a hex digit.
// Takes the code unit (parser.source.charCodeAt(...)), not the one-character
// string, like C's uint8_t.
function pm_regexp_hex_digit_value(code) {
    if (code >= 48 && code <= 57) return code - 48; // '0'..'9'
    if (code >= 97 && code <= 102) return code - 97 + 10; // 'a'..'f'
    if (code >= 65 && code <= 70) return code - 65 + 10; // 'A'..'F'
    return -1;
}

// Range quantifiers are a special class of quantifiers that look like
//
// * {digit}
// * {digit,}
// * {digit,digit}
// * {,digit}
//
// Unfortunately, if there are any spaces in between, then this just becomes a
// regular character match expression and we have to backtrack. So when this
// function first starts running, we'll create a "save" point and then attempt
// to parse the quantifier. If it fails, we'll restore the save point and
// return.
//
// Note that by the time we've hit this function, the lbrace has already been
// consumed so we're in the start state.
// True if `char` (a one-character string, or undefined past the end of the
// source) is an ASCII digit. String comparison operators are lexicographic
// per UTF-16 code unit, and "0"-"9" are contiguous, so this is exact.
function pm_regexp_char_is_digit(char) {
    return char >= "0" && char <= "9";
}

function pm_regexp_parse_range_quantifier(parser) {
    const savepoint = parser.cursor;

    let state = PM_REGEXP_RANGE_QUANTIFIER_STATE_START;

    while (true) {
        if (parser.cursor >= parser.end) {
            parser.cursor = savepoint;
            return true;
        }

        const char = parser.source[parser.cursor];

        switch (state) {
            case PM_REGEXP_RANGE_QUANTIFIER_STATE_START:
                if (pm_regexp_char_is_digit(char)) {
                    parser.cursor++;
                    state = PM_REGEXP_RANGE_QUANTIFIER_STATE_MINIMUM;
                } else if (char === ",") {
                    parser.cursor++;
                    state = PM_REGEXP_RANGE_QUANTIFIER_STATE_COMMA;
                } else {
                    parser.cursor = savepoint;
                    return true;
                }
                break;
            case PM_REGEXP_RANGE_QUANTIFIER_STATE_MINIMUM:
                if (pm_regexp_char_is_digit(char)) {
                    parser.cursor++;
                } else if (char === ",") {
                    parser.cursor++;
                    state = PM_REGEXP_RANGE_QUANTIFIER_STATE_MAXIMUM;
                } else if (char === "}") {
                    parser.cursor++;
                    return true;
                } else {
                    parser.cursor = savepoint;
                    return true;
                }
                break;
            case PM_REGEXP_RANGE_QUANTIFIER_STATE_COMMA:
                if (pm_regexp_char_is_digit(char)) {
                    parser.cursor++;
                    state = PM_REGEXP_RANGE_QUANTIFIER_STATE_MAXIMUM;
                } else {
                    parser.cursor = savepoint;
                    return true;
                }
                break;
            case PM_REGEXP_RANGE_QUANTIFIER_STATE_MAXIMUM:
                if (pm_regexp_char_is_digit(char)) {
                    parser.cursor++;
                } else if (char === "}") {
                    parser.cursor++;
                    return true;
                } else {
                    parser.cursor = savepoint;
                    return true;
                }
                break;
        }
    }
}

// quantifier : star-quantifier
//            | plus-quantifier
//            | optional-quantifier
//            | range-quantifier
//            | <empty>
//            ;
function pm_regexp_parse_quantifier(parser) {
    while (!pm_regexp_char_is_eof(parser)) {
        switch (parser.source[parser.cursor]) {
            case "*":
            case "+":
            case "?":
                parser.cursor++;
                break;
            case "{":
                parser.cursor++;
                if (!pm_regexp_parse_range_quantifier(parser)) return false;
                break;
            default:
                // In this case there is no quantifier.
                return true;
        }
    }

    return true;
}

// match-posix-class : '[' '[' ':' '^'? CHAR+ ':' ']' ']'
//                   ;
function pm_regexp_parse_posix_class(parser) {
    if (!pm_regexp_char_expect(parser, ":")) {
        return false;
    }

    pm_regexp_char_accept(parser, "^");

    return (
        pm_regexp_char_find(parser, ":") &&
        pm_regexp_char_expect(parser, "]") &&
        pm_regexp_char_expect(parser, "]")
    );
}

// Unicode property tiers. C's comment:
//
// - POSIX properties (Alnum, Alpha, ASCII, Blank, Cntrl, Digit, Graph, Lower,
//   Print, Punct, Space, Upper, XDigit, Word): valid in all encodings.
// - Script properties (Hiragana, Katakana, Han, Latin, Greek, Cyrillic):
//   valid in EUC-JP (/e), Windows-31J (/s), and UTF-8 (/u), but not
//   ASCII-8BIT (/n).
// - Unicode-only properties (general categories like L, Ll, Lu, etc., plus
//   Any, Assigned): valid only in UTF-8 (/u).
const PM_REGEXP_PROPERTY_POSIX = 0;
const PM_REGEXP_PROPERTY_SCRIPT = 1;
const PM_REGEXP_PROPERTY_UNICODE = 2;

// Classify a property name. The name may start with '^' for negation, which
// is skipped before matching. C dispatches on the byte length and
// case-compares (pm_strncasecmp) against each candidate; the JS port takes
// the slice and lowercases it - the candidate list is all-lowercase ASCII.
function pm_regexp_classify_property(parser, name_start, length) {
    if (length > 0 && parser.source[name_start] === "^") {
        name_start++;
        length--;
    }

    const name = parser.source.slice(name_start, name_start + length).toLowerCase();

    switch (length) {
        case 3:
            if (name === "han") return PM_REGEXP_PROPERTY_SCRIPT;
            break;
        case 4:
            if (name === "word") return PM_REGEXP_PROPERTY_POSIX;
            break;
        case 5:
            /* Most properties are length 5, so dispatch on first character. */
            switch (parser.source.charCodeAt(name_start) | 0x20) {
                case 97: // 'a'
                    if (name === "alnum") return PM_REGEXP_PROPERTY_POSIX;
                    if (name === "alpha") return PM_REGEXP_PROPERTY_POSIX;
                    if (name === "ascii") return PM_REGEXP_PROPERTY_POSIX;
                    break;
                case 98: // 'b'
                    if (name === "blank") return PM_REGEXP_PROPERTY_POSIX;
                    break;
                case 99: // 'c'
                    if (name === "cntrl") return PM_REGEXP_PROPERTY_POSIX;
                    break;
                case 100: // 'd'
                    if (name === "digit") return PM_REGEXP_PROPERTY_POSIX;
                    break;
                case 103: // 'g'
                    if (name === "graph") return PM_REGEXP_PROPERTY_POSIX;
                    if (name === "greek") return PM_REGEXP_PROPERTY_SCRIPT;
                    break;
                case 108: // 'l'
                    if (name === "lower") return PM_REGEXP_PROPERTY_POSIX;
                    if (name === "latin") return PM_REGEXP_PROPERTY_SCRIPT;
                    break;
                case 112: // 'p'
                    if (name === "print") return PM_REGEXP_PROPERTY_POSIX;
                    if (name === "punct") return PM_REGEXP_PROPERTY_POSIX;
                    break;
                case 115: // 's'
                    if (name === "space") return PM_REGEXP_PROPERTY_POSIX;
                    break;
                case 117: // 'u'
                    if (name === "upper") return PM_REGEXP_PROPERTY_POSIX;
                    break;
            }
            break;
        case 6:
            if (name === "xdigit") return PM_REGEXP_PROPERTY_POSIX;
            break;
        case 8:
            if (name === "hiragana") return PM_REGEXP_PROPERTY_SCRIPT;
            if (name === "katakana") return PM_REGEXP_PROPERTY_SCRIPT;
            if (name === "cyrillic") return PM_REGEXP_PROPERTY_SCRIPT;
            break;
    }

    // Everything else is Unicode-only (general categories, other scripts, etc.).
    return PM_REGEXP_PROPERTY_UNICODE;
}

// Check for and skip a `\p{...}` or `\P{...}` Unicode property escape. The
// cursor should be pointing at 'p' or 'P' when this is called. If a property
// escape is found, record it on the regexp parser and advance past the
// closing '}'.
function pm_regexp_parse_property_escape(parser) {
    // assert(parser.source[parser.cursor] === 'p' || parser.source[parser.cursor] === 'P')

    if (parser.cursor + 1 < parser.end && parser.source[parser.cursor + 1] === "{") {
        const name_start = parser.cursor + 2;
        let search = name_start;

        while (search < parser.end && parser.source[search] !== "}") search++;

        if (search < parser.end) {
            const name_length = search - name_start;
            parser.has_property_escape = true;

            const type = pm_regexp_classify_property(parser, name_start, name_length);

            // Track the first non-POSIX property name (for /n error messages).
            if (type >= PM_REGEXP_PROPERTY_SCRIPT && parser.property_name === null) {
                parser.property_name = name_start;
                parser.property_name_length = name_length;
            }

            // Track the first Unicode-only property name (for /e, /s error messages).
            if (type === PM_REGEXP_PROPERTY_UNICODE) {
                parser.has_unicode_property_escape = true;
                if (parser.unicode_property_name === null) {
                    parser.unicode_property_name = name_start;
                    parser.unicode_property_name_length = name_length;
                }
            }

            parser.cursor = search + 1; // skip past '}'
            return true;
        }
    }

    // Not a property escape, just skip the single character after '\'.
    parser.cursor++;
    return false;
}

function pm_regexp_char_is_whitespace(code) {
    return code === 32 || (code >= 9 && code <= 13);
}

// Validate and skip a \u escape sequence in a regular expression. The cursor
// should be pointing at the character after 'u' when this is called. This
// handles both the \u{NNNN MMMM} and \uNNNN forms. Also tracks encoding
// state for validation.
function pm_regexp_parse_unicode_escape(parser) {
    const escape_start = parser.cursor - 2; // points to '\'

    if (pm_regexp_char_is_eof(parser)) {
        pm_regexp_parse_error(parser, escape_start, parser.cursor, "invalid Unicode escape");
        return;
    }

    if (parser.source[parser.cursor] === "{") {
        parser.cursor++; // skip '{'

        // Skip leading whitespace.
        while (!pm_regexp_char_is_eof(parser) && pm_regexp_char_is_whitespace(parser.source.charCodeAt(parser.cursor))) {
            parser.cursor++;
        }

        let has_codepoint = false;

        while (!pm_regexp_char_is_eof(parser) && parser.source[parser.cursor] !== "}") {
            // Parse the hex digits to compute the codepoint value.
            let value = 0;
            let hex_count = 0;

            let digit;
            while (!pm_regexp_char_is_eof(parser) && (digit = pm_regexp_hex_digit_value(parser.source.charCodeAt(parser.cursor))) >= 0) {
                value = (value << 4) | digit;
                hex_count++;
                parser.cursor++;
            }

            if (hex_count === 0) {
                // Skip to '}' or end of regexp to find the full extent.
                while (!pm_regexp_char_is_eof(parser) && parser.source[parser.cursor] !== "}") {
                    parser.cursor++;
                }

                let escape_end = parser.cursor;
                if (!pm_regexp_char_is_eof(parser)) {
                    escape_end++;
                    parser.cursor++; // skip '}'
                }

                pm_regexp_parse_error_format(parser, escape_start, escape_end, PM_ERR_ESCAPE_INVALID_UNICODE_LIST, escape_end - escape_start, parser.source.slice(escape_start, escape_end));
                return;
            }

            if (hex_count > 6) {
                pm_regexp_parse_error(parser, escape_start, parser.cursor, "invalid Unicode range");
            }

            // Track encoding state for this codepoint.
            if (value >= 0x80) {
                parser.has_unicode_escape = true;
                parser.explicit_encoding = PM_ENCODING_UTF_8_ENTRY;
                parser.last_escape_was_unicode = true;
                pm_regexp_hex_group_boundary(parser);
            }

            // Check for invalid Unicode range (surrogates or > 0x10FFFF).
            if (value > 0x10ffff || (value >= 0xd800 && value <= 0xdfff)) {
                parser.invalid_unicode_range = true;
            }

            has_codepoint = true;

            // Skip whitespace between codepoints.
            while (!pm_regexp_char_is_eof(parser) && pm_regexp_char_is_whitespace(parser.source.charCodeAt(parser.cursor))) {
                parser.cursor++;
            }
        }

        if (pm_regexp_char_is_eof(parser)) {
            pm_regexp_parse_error(parser, escape_start, parser.cursor, "unterminated Unicode escape");
        } else {
            if (!has_codepoint) {
                pm_regexp_parse_error_format(parser, escape_start, parser.cursor + 1, PM_ERR_ESCAPE_INVALID_UNICODE_LIST, parser.cursor + 1 - escape_start, parser.source.slice(escape_start, parser.cursor + 1));
            }
            parser.cursor++; // skip '}'
        }
    } else {
        // \uNNNN form - need exactly 4 hex digits.
        let value = 0;
        let hex_count = 0;

        let digit;
        while (hex_count < 4 && !pm_regexp_char_is_eof(parser) && (digit = pm_regexp_hex_digit_value(parser.source.charCodeAt(parser.cursor))) >= 0) {
            value = (value << 4) | digit;
            hex_count++;
            parser.cursor++;
        }

        if (hex_count < 4) {
            pm_regexp_parse_error(parser, escape_start, parser.cursor, "invalid Unicode escape");
        } else if (value >= 0x80) {
            parser.has_unicode_escape = true;
            parser.explicit_encoding = PM_ENCODING_UTF_8_ENTRY;
            parser.last_escape_was_unicode = true;
            pm_regexp_hex_group_boundary(parser);
        }

        // Check for invalid Unicode range.
        if (hex_count === 4 && (value > 0x10ffff || (value >= 0xd800 && value <= 0xdfff))) {
            parser.invalid_unicode_range = true;
        }
    }
}

// Parse a \x escape and return the byte value. The cursor should be pointing
// at the character after 'x'. Returns -1 if no hex digits follow.
function pm_regexp_parse_hex_escape(parser) {
    let value = -1;

    if (!pm_regexp_char_is_eof(parser)) {
        let digit = pm_regexp_hex_digit_value(parser.source.charCodeAt(parser.cursor));
        if (digit >= 0) {
            value = digit;
            parser.cursor++;

            if (!pm_regexp_char_is_eof(parser)) {
                digit = pm_regexp_hex_digit_value(parser.source.charCodeAt(parser.cursor));
                if (digit >= 0) {
                    value = (value << 4) | digit;
                    parser.cursor++;
                }
            }
        }
    }

    if (value >= 0) {
        pm_regexp_track_hex_escape(parser, value & 0xff);
    }

    return value;
}

// Parse a backslash escape sequence in a regexp, handling \u (unicode),
// \p/\P (property), \x (hex), and other single-character escapes. Also
// tracks encoding state for \M-x and \C-\M-x escapes.
function pm_regexp_parse_backslash_escape(parser) {
    if (pm_regexp_char_is_eof(parser)) return;

    switch (parser.source[parser.cursor]) {
        case "u":
            parser.cursor++; // skip 'u'
            pm_regexp_parse_unicode_escape(parser);
            break;
        case "p":
        case "P":
            pm_regexp_parse_property_escape(parser);
            break;
        case "x":
            parser.cursor++; // skip 'x'
            pm_regexp_parse_hex_escape(parser);
            break;
        case "M":
            // \M-x produces (x | 0x80), always >= 0x80
            if (parser.cursor + 2 < parser.end && parser.source[parser.cursor + 1] === "-") {
                parser.cursor += 2; // skip 'M-'
                if (!pm_regexp_char_is_eof(parser)) {
                    if (parser.source[parser.cursor] === "\\") {
                        parser.cursor++;
                        // \M-\C-x or \M-\cx - the resulting byte is always
                        // >= 0x80; just track it as a hex escape >= 0x80.
                        pm_regexp_parse_backslash_escape(parser);
                    } else {
                        parser.cursor++;
                    }
                    // \M-x always produces a byte >= 0x80
                    pm_regexp_track_hex_escape(parser, 0x80);
                }
            } else {
                parser.cursor++;
            }
            break;
        case "C":
            // \C-x produces (x & 0x1F)
            if (parser.cursor + 2 < parser.end && parser.source[parser.cursor + 1] === "-") {
                parser.cursor += 2; // skip 'C-'
                if (!pm_regexp_char_is_eof(parser)) {
                    if (parser.source[parser.cursor] === "\\") {
                        parser.cursor++;
                        pm_regexp_parse_backslash_escape(parser);
                    } else {
                        parser.cursor++;
                    }
                }
            } else {
                parser.cursor++;
            }
            break;
        case "c":
            // \cx produces (x & 0x1F)
            parser.cursor++; // skip 'c'
            if (!pm_regexp_char_is_eof(parser)) {
                if (parser.source[parser.cursor] === "\\") {
                    parser.cursor++;
                    pm_regexp_parse_backslash_escape(parser);
                } else {
                    parser.cursor++;
                }
            }
            break;
        default:
            pm_regexp_hex_group_boundary(parser);
            parser.cursor++;
            break;
    }
}

// match-char-set : '[' '^'? (match-range | match-char)* ']'
//                ;
function pm_regexp_parse_character_set(parser, depth) {
    pm_regexp_char_accept(parser, "^");

    while (!pm_regexp_char_is_eof(parser) && parser.source[parser.cursor] !== "]") {
        switch (parser.source[parser.cursor++]) {
            case "[":
                pm_regexp_parse_lbracket(parser, depth + 1);
                break;
            case "\\":
                pm_regexp_parse_backslash_escape(parser);
                break;
            default:
                // We've already advanced the cursor by one. If the character
                // was non-ASCII, count it as a non-ASCII literal. (C also
                // validates multibyte characters here - UNI-BUILD, dead.)
                if (parser.source.charCodeAt(parser.cursor - 1) >= 0x80) {
                    parser.non_ascii_literal_count++;
                }
                break;
        }
    }

    return pm_regexp_char_expect(parser, "]");
}

// A left bracket can either mean a POSIX class or a character set.
function pm_regexp_parse_lbracket(parser, depth) {
    if (depth >= PM_REGEXP_PARSE_DEPTH_MAX) {
        pm_regexp_parse_error(parser, parser.start, parser.end, "parse depth limit over");
        return false;
    }

    if ((parser.cursor < parser.end) && parser.source[parser.cursor] === "]") {
        parser.cursor++;
        pm_regexp_parse_error(parser, parser.cursor - 1, parser.cursor, "empty char-class");
        return true;
    }

    const reset = parser.cursor;

    if ((parser.cursor + 2 < parser.end) && parser.source[parser.cursor] === "[" && parser.source[parser.cursor + 1] === ":") {
        parser.cursor++;
        if (pm_regexp_parse_posix_class(parser)) return true;

        parser.cursor = reset;
    }

    return pm_regexp_parse_character_set(parser, depth);
}

// Initialize a new set of options to their default values.
function pm_regexp_options_init(options) {
    options.values.fill(PM_REGEXP_OPTION_STATE_INVALID);
    options.values["i".charCodeAt(0) - PRISM_REGEXP_OPTION_STATE_SLOT_MINIMUM] = PM_REGEXP_OPTION_STATE_TOGGLEABLE;
    options.values["m".charCodeAt(0) - PRISM_REGEXP_OPTION_STATE_SLOT_MINIMUM] = PM_REGEXP_OPTION_STATE_TOGGLEABLE;
    options.values["x".charCodeAt(0) - PRISM_REGEXP_OPTION_STATE_SLOT_MINIMUM] = PM_REGEXP_OPTION_STATE_TOGGLEABLE;
    options.values["d".charCodeAt(0) - PRISM_REGEXP_OPTION_STATE_SLOT_MINIMUM] = PM_REGEXP_OPTION_STATE_ADDABLE;
    options.values["a".charCodeAt(0) - PRISM_REGEXP_OPTION_STATE_SLOT_MINIMUM] = PM_REGEXP_OPTION_STATE_ADDABLE;
    options.values["u".charCodeAt(0) - PRISM_REGEXP_OPTION_STATE_SLOT_MINIMUM] = PM_REGEXP_OPTION_STATE_ADDABLE;
}

// Attempt to add the given option to the set of options. Returns true if it was
// added, false if it was already present.
function pm_regexp_options_add(options, key) {
    if (key >= PRISM_REGEXP_OPTION_STATE_SLOT_MINIMUM && key <= PRISM_REGEXP_OPTION_STATE_SLOT_MAXIMUM) {
        key = key - PRISM_REGEXP_OPTION_STATE_SLOT_MINIMUM;

        switch (options.values[key]) {
            case PM_REGEXP_OPTION_STATE_INVALID:
            case PM_REGEXP_OPTION_STATE_REMOVED:
                return false;
            case PM_REGEXP_OPTION_STATE_TOGGLEABLE:
            case PM_REGEXP_OPTION_STATE_ADDABLE:
                options.values[key] = PM_REGEXP_OPTION_STATE_ADDED;
                return true;
            case PM_REGEXP_OPTION_STATE_ADDED:
                return true;
        }
    }

    return false;
}

// Attempt to remove the given option from the set of options. Returns true if
// it was removed, false if it was already absent.
function pm_regexp_options_remove(options, key) {
    if (key >= PRISM_REGEXP_OPTION_STATE_SLOT_MINIMUM && key <= PRISM_REGEXP_OPTION_STATE_SLOT_MAXIMUM) {
        key = key - PRISM_REGEXP_OPTION_STATE_SLOT_MINIMUM;

        switch (options.values[key]) {
            case PM_REGEXP_OPTION_STATE_INVALID:
            case PM_REGEXP_OPTION_STATE_ADDABLE:
                return false;
            case PM_REGEXP_OPTION_STATE_TOGGLEABLE:
            case PM_REGEXP_OPTION_STATE_ADDED:
                options.values[key] = PM_REGEXP_OPTION_STATE_REMOVED;
                return true;
        }
    }

    return false;
}

// True if the given key is set in the options.
function pm_regexp_options_state(options, key) {
    if (key >= PRISM_REGEXP_OPTION_STATE_SLOT_MINIMUM && key <= PRISM_REGEXP_OPTION_STATE_SLOT_MAXIMUM) {
        key = key - PRISM_REGEXP_OPTION_STATE_SLOT_MINIMUM;
        return options.values[key];
    }

    return false;
}

// Groups can have quite a few different patterns for syntax. They basically
// just wrap a set of expressions, but they can potentially have options after a
// question mark. If there _isn't_ a question mark, then it's just a set of
// expressions. If there _is_, then here are the options:
//
// * (?#...)                       - inline comments
// * (?:subexp)                    - non-capturing group
// * (?=subexp)                    - positive lookahead
// * (?!subexp)                    - negative lookahead
// * (?>subexp)                    - atomic group
// * (?~subexp)                    - absence operator
// * (?<=subexp)                   - positive lookbehind
// * (?<!subexp)                   - negative lookbehind
// * (?<name>subexp)               - named capturing group
// * (?'name'subexp)               - named capturing group
// * (?(cond)yes-subexp)           - conditional expression
// * (?(cond)yes-subexp|no-subexp) - conditional expression
// * (?imxdau-imx)                 - turn on and off configuration
// * (?imxdau-imx:subexp)          - turn on and off configuration for an expression
function pm_regexp_parse_group(parser, depth) {
    if (depth >= PM_REGEXP_PARSE_DEPTH_MAX) {
        pm_regexp_parse_error(parser, parser.start, parser.end, "parse depth limit over");
        return false;
    }

    const group_start = parser.cursor;

    const options = { values: new Uint8Array(PRISM_REGEXP_OPTION_STATE_SLOTS) };
    pm_regexp_options_init(options);

    // First, parse any options for the group.
    if (pm_regexp_char_accept(parser, "?")) {
        if (pm_regexp_char_is_eof(parser)) {
            pm_regexp_parse_error(parser, group_start, parser.cursor, "end pattern in group");
            return false;
        }

        switch (parser.source[parser.cursor]) {
            case "#": { // inline comments
                parser.cursor++;
                if (pm_regexp_char_is_eof(parser)) {
                    pm_regexp_parse_error(parser, group_start, parser.cursor, "end pattern in group");
                    return false;
                }

                // UNI-BUILD: C has a slow path here for when
                // parser.encoding_changed && parser.encoding.multibyte, iterating
                // character-by-character because \ can be a trailing byte in some
                // multibyte encodings. encoding_changed is never set in this
                // build (single encoding, no encoding-change callback fires), so
                // that slow path is dropped; this fast path (safe to check
                // backward for \ since it cannot be a trailing character here)
                // always runs.
                let found = pm_regexp_char_find(parser, ")");

                while (found && (parser.start <= parser.cursor - 2) && (parser.source[parser.cursor - 2] === "\\")) {
                    found = pm_regexp_char_find(parser, ")");
                }

                return found;
            }
            case ":": // non-capturing group
            case "=": // positive lookahead
            case "!": // negative lookahead
            case ">": // atomic group
            case "~": // absence operator
                parser.cursor++;
                break;
            case "<":
                parser.cursor++;
                if (pm_regexp_char_is_eof(parser)) {
                    pm_regexp_parse_error(parser, group_start, parser.cursor, "end pattern with unmatched parenthesis");
                    return false;
                }

                switch (parser.source[parser.cursor]) {
                    case "=": // positive lookbehind
                    case "!": // negative lookbehind
                        parser.cursor++;
                        break;
                    default: { // named capture group
                        const start = parser.cursor;
                        if (!pm_regexp_char_find(parser, ">")) {
                            return false;
                        }

                        if (parser.cursor - start === 1) {
                            pm_regexp_parse_error(parser, start, parser.cursor, "group name is empty");
                        }

                        if (parser.name_callback != null) {
                            pm_regexp_parser_named_capture(parser, start, parser.cursor - 1);
                        }

                        break;
                    }
                }
                break;
            case "'": { // named capture group
                parser.cursor++;
                const start = parser.cursor;
                if (!pm_regexp_char_find(parser, "'")) {
                    return false;
                }

                if (parser.name_callback != null) {
                    pm_regexp_parser_named_capture(parser, start, parser.cursor - 1);
                }

                break;
            }
            case "(": // conditional expression
                if (!pm_regexp_char_find(parser, ")")) {
                    return false;
                }
                break;
            case "i": case "m": case "x": case "d": case "a": case "u": // options
                while (!pm_regexp_char_is_eof(parser) && parser.source[parser.cursor] !== "-" && parser.source[parser.cursor] !== ":" && parser.source[parser.cursor] !== ")") {
                    if (!pm_regexp_options_add(options, (parser.source.charCodeAt(parser.cursor) || 0))) {
                        return false;
                    }
                    parser.cursor++;
                }

                if (pm_regexp_char_is_eof(parser)) {
                    return false;
                }

                // If we are at the end of the group of options and there is no
                // subexpression, then we are going to be setting the options
                // for the parent group. In this case we are safe to return now.
                if (parser.source[parser.cursor] === ")") {
                    if (pm_regexp_options_state(options, "x".charCodeAt(0)) === PM_REGEXP_OPTION_STATE_ADDED) {
                        parser.extended_mode = true;
                    }

                    parser.cursor++;
                    return true;
                }

                // If we hit a -, then we're done parsing options.
                if (parser.source[parser.cursor] !== "-") break;

                // falls through
            case "-":
                parser.cursor++;
                while (!pm_regexp_char_is_eof(parser) && parser.source[parser.cursor] !== ":" && parser.source[parser.cursor] !== ")") {
                    if (!pm_regexp_options_remove(options, (parser.source.charCodeAt(parser.cursor) || 0))) {
                        return false;
                    }
                    parser.cursor++;
                }

                if (pm_regexp_char_is_eof(parser)) {
                    return false;
                }

                // If we are at the end of the group of options and there is no
                // subexpression, then we are going to be setting the options
                // for the parent group. In this case we are safe to return now.
                if (parser.source[parser.cursor] === ")") {
                    switch (pm_regexp_options_state(options, "x".charCodeAt(0))) {
                        case PM_REGEXP_OPTION_STATE_ADDED:
                            parser.extended_mode = true;
                            break;
                        case PM_REGEXP_OPTION_STATE_REMOVED:
                            parser.extended_mode = false;
                            break;
                    }

                    parser.cursor++;
                    return true;
                }

                break;
            default:
                parser.cursor++;
                pm_regexp_parse_error(parser, parser.cursor - 1, parser.cursor, "undefined group option");
                break;
        }
    }

    const extended_mode = parser.extended_mode;
    switch (pm_regexp_options_state(options, "x".charCodeAt(0))) {
        case PM_REGEXP_OPTION_STATE_ADDED:
            parser.extended_mode = true;
            break;
        case PM_REGEXP_OPTION_STATE_REMOVED:
            parser.extended_mode = false;
            break;
    }

    // Now, parse the expressions within this group.
    while (!pm_regexp_char_is_eof(parser) && parser.source[parser.cursor] !== ")") {
        if (!pm_regexp_parse_expression(parser, depth + 1)) {
            parser.extended_mode = extended_mode;
            return false;
        }
        pm_regexp_char_accept(parser, "|");
    }

    // Finally, make sure we have a closing parenthesis.
    parser.extended_mode = extended_mode;
    if (pm_regexp_char_expect(parser, ")")) return true;

    pm_regexp_parse_error(parser, group_start, parser.cursor, "end pattern with unmatched parenthesis");
    return false;
}

// item : anchor
//      | match-posix-class
//      | match-char-set
//      | match-char-class
//      | match-char-prop
//      | match-char
//      | match-any
//      | group
//      | quantified
//      ;
function pm_regexp_parse_item(parser, depth) {
    switch (parser.source[parser.cursor]) {
        case "^":
        case "$":
            parser.cursor++;
            return pm_regexp_parse_quantifier(parser);
        case "\\":
            parser.cursor++;
            pm_regexp_parse_backslash_escape(parser);
            return pm_regexp_parse_quantifier(parser);
        case "(":
            parser.cursor++;
            return pm_regexp_parse_group(parser, depth) && pm_regexp_parse_quantifier(parser);
        case "[":
            parser.cursor++;
            return pm_regexp_parse_lbracket(parser, depth) && pm_regexp_parse_quantifier(parser);
        case "*":
        case "?":
        case "+":
            parser.cursor++;
            pm_regexp_parse_error(parser, parser.cursor - 1, parser.cursor, "target of repeat operator is not specified");
            return true;
        case ")":
            parser.cursor++;
            pm_regexp_parse_error(parser, parser.cursor - 1, parser.cursor, "unmatched close parenthesis");
            return true;
        case "#":
            if (parser.extended_mode) {
                if (!pm_regexp_char_find(parser, "\n")) parser.cursor = parser.end;
                return true;
            }
        // falls through
        default: {
            // UNI-BUILD: C falls back to parser.encoding.char_width when
            // parser.encoding_changed; that flag is never set in this build
            // (see the group-comment case above), so this always uses the
            // plain UTF-8 char width. C's single-byte-encoding arm of the
            // width === 0 case (count the byte as a non-ASCII literal) is
            // dead with encoding_changed false.
            const width = pm_encoding_utf_8_char_width(parser.source, parser.cursor, parser.end - parser.cursor);

            if (width === 0) return false; // TODO: add appropriate error

            // Count non-ASCII literal characters.
            for (let i = 0; i < width; i++) {
                if (parser.source.charCodeAt(parser.cursor + i) >= 0x80) parser.non_ascii_literal_count++;
            }

            parser.cursor += width;

            return pm_regexp_parse_quantifier(parser);
        }
    }
}

// expression : item+
//            ;
function pm_regexp_parse_expression(parser, depth) {
    if (depth >= PM_REGEXP_PARSE_DEPTH_MAX) {
        pm_regexp_parse_error(parser, parser.start, parser.end, "parse depth limit over");
        return false;
    }

    if (!pm_regexp_parse_item(parser, depth)) {
        return false;
    }

    while (!pm_regexp_char_is_eof(parser) && parser.source[parser.cursor] !== ")" && parser.source[parser.cursor] !== "|") {
        if (!pm_regexp_parse_item(parser, depth)) {
            return false;
        }
    }

    return true;
}

// pattern : EOF
//         | expression EOF
//         | expression '|' pattern
//         ;
function pm_regexp_parse_pattern(parser) {
    do {
        if (pm_regexp_char_is_eof(parser)) return true;
        if (!pm_regexp_parse_expression(parser, 0)) return false;
    } while (pm_regexp_char_accept(parser, "|"));

    return pm_regexp_char_is_eof(parser);
}

// Defense in depth: PM_REGEXP_PARSE_DEPTH_MAX is tuned empirically
// against this build's actual stack usage (see its definition above),
// not derived from a portable guarantee. If some other environment
// still overflows the stack before that counted limit is reached,
// degrade to a normal parse error instead of crashing the process.
function pm_regexp_parse_pattern_guarded(parser) {
    try {
        pm_regexp_parse_pattern(parser);
    } catch (error) {
        if (error instanceof RangeError) {
            pm_regexp_parse_error(parser, parser.start, parser.end, "parse depth limit over");
            return;
        }
        throw error;
    }
}

// ---------------------------------------------------------------------------
// Encoding validation
// ---------------------------------------------------------------------------

// UTF-8's char_width from encoding.c, run over the *byte values* stored in
// the hex escape buffer (each entry is the 0..255 value of one \x/\M escape).
function pm_utf_8_byte_width(buffer, index, limit) {
    const b = buffer[index];
    if (b < 0x80) return 1;
    if (
        index + 1 < limit && b >= 0xc2 && b <= 0xdf &&
        buffer[index + 1] >= 0x80 && buffer[index + 1] <= 0xbf
    ) return 2;
    if (
        index + 2 < limit &&
        ((b === 0xe0 && buffer[index + 1] >= 0xa0 && buffer[index + 1] <= 0xbf) ||
         (b >= 0xe1 && b <= 0xec) ||
         (b === 0xed && buffer[index + 1] >= 0x80 && buffer[index + 1] <= 0x9f) ||
         (b >= 0xee && b <= 0xef)) &&
        buffer[index + 1] >= 0x80 && buffer[index + 1] <= 0xbf &&
        buffer[index + 2] >= 0x80 && buffer[index + 2] <= 0xbf
    ) return 3;
    if (
        index + 3 < limit &&
        ((b === 0xf0 && buffer[index + 1] >= 0x90 && buffer[index + 1] <= 0xbf) ||
         (b >= 0xf1 && b <= 0xf3) ||
         (b === 0xf4 && buffer[index + 1] >= 0x80 && buffer[index + 1] <= 0x8f)) &&
        buffer[index + 1] >= 0x80 && buffer[index + 1] <= 0xbf &&
        buffer[index + 2] >= 0x80 && buffer[index + 2] <= 0xbf &&
        buffer[index + 3] >= 0x80 && buffer[index + 3] <= 0xbf
    ) return 4;
    return 0;
}

// Validate that groups of hex escape bytes in the buffer form valid multibyte
// characters in the source encoding (UNI-BUILD: the emulated UTF-8). Groups
// are separated by 0x00 sentinels. UNI-BUILD model gap: C validates against
// the *modifier* encoding (/e, /s) or the explicit encoding; this build only
// emulates UTF-8, so every validation here uses UTF-8 byte-width rules.
function pm_regexp_validate_hex_escapes(buffer) {
    let i = 0;

    while (i < buffer.length) {
        const group_start = i;
        while (i < buffer.length && buffer[i] !== 0x00) i++;

        for (let j = group_start; j < i; ) {
            const width = pm_utf_8_byte_width(buffer, j, i);
            if (width === 0) return false;
            j += width;
        }

        if (i < buffer.length) i++; // skip sentinel
    }

    return true;
}

// The error text the encoding diagnostics quote: C passes the *unescaped*
// content (where Ruby escapes like \M-\C-? are resolved to bytes but regexp
// escapes like \u{80} are preserved as text) and its length as %.*s args.
// Stored on the state by pm_regexp_validate_encoding below.

// The name the encoding diagnostics quote for the *source* encoding. C reads
// parser->encoding->name; in this UNI-BUILD every parser.encoding is the one
// emulated entry (named "UTF-16" for its char-width model), so the declared
// name from the magic comment / encoding option is the faithful one.
function pm_regexp_source_encoding_name(parser) {
    return parser.parser.encoding_comment_name ?? parser.encoding.name;
}

// Validate encoding for a regexp with an encoding modifier ('e', 's', 'u',
// 'n') and compute the encoding flags to set on the node.
function pm_regexp_validate_encoding_modifier(parser, ascii_only, flags, modifier) {
    // There's special validation logic if a string does not contain any
    // character escape sequences.
    if (parser.explicit_encoding === null) {
        if (ascii_only) {
            // Check property escapes against the modifier's encoding tier.
            // /n (ASCII-8BIT): only POSIX properties are valid.
            // /e, /s: POSIX and script properties are valid.
            // /u: all properties are valid.
            if (modifier === "n" && parser.property_name !== null) {
                pm_regexp_encoding_error(parser, PM_ERR_REGEXP_INVALID_CHAR_PROPERTY,
                    parser.property_name_length, parser.source.slice(parser.property_name, parser.property_name + parser.property_name_length),
                    parser.error_length, parser.error_source);
            } else if (modifier !== "u" && parser.has_unicode_property_escape) {
                pm_regexp_encoding_error(parser, PM_ERR_REGEXP_INVALID_CHAR_PROPERTY,
                    parser.unicode_property_name_length, parser.source.slice(parser.unicode_property_name, parser.unicode_property_name + parser.unicode_property_name_length),
                    parser.error_length, parser.error_source);
            }
            return modifier === "n" ? PM_REGULAR_EXPRESSION_FLAGS_FORCED_US_ASCII_ENCODING : flags;
        }

        // UNI-BUILD: C errors here on US-ASCII *source* with non-ASCII
        // literals (one invalid-multibyte-char error per literal); the source
        // encoding is the emulated UTF-8 entry, so that arm is dropped.
        // C's `parser->encoding != modifier_encoding` reduces to "the
        // modifier is not 'u'", since 'n'/'e'/'s' select encodings that
        // differ from the UTF-8 source encoding.
        if (modifier !== "u") {
            pm_regexp_encoding_error(parser, PM_ERR_REGEXP_ENCODING_OPTION_MISMATCH, modifier, pm_regexp_source_encoding_name(parser));

            // (modifier === 'n' && !ascii_only): !ascii_only holds here.
            if (modifier === "n") {
                // C formats the content through pm_regexp_format_for_error;
                // that fast-paths the UTF-8 source encoding to verbatim text.
                pm_regexp_encoding_error(parser, PM_ERR_REGEXP_NON_ESCAPED_MBC, parser.error_length, parser.error_source);
            }
        }

        return flags;
    }

    // Mixed unicode + hex escapes.
    if (parser.has_unicode_escape && parser.has_hex_escape) {
        if (modifier === "n") {
            if (parser.last_escape_was_unicode) {
                pm_regexp_encoding_error(parser, PM_ERR_REGEXP_UTF8_CHAR_NON_UTF8_REGEXP, parser.error_length, parser.error_source);
            } else {
                pm_regexp_encoding_error(parser, PM_ERR_REGEXP_ESCAPED_NON_ASCII_IN_UTF8, parser.error_length, parser.error_source);
            }
        } else {
            if (!pm_regexp_validate_hex_escapes(parser.hex_escape_buffer)) {
                pm_regexp_encoding_error(parser, PM_ERR_INVALID_MULTIBYTE_ESCAPE, parser.error_length, parser.error_source);
            }
        }

        return flags;
    }

    if (modifier !== "u" && parser.explicit_encoding === PM_ENCODING_UTF_8_ENTRY) {
        if (parser.last_escape_was_unicode) {
            pm_regexp_encoding_error(parser, PM_ERR_REGEXP_INCOMPAT_CHAR_ENCODING, parser.error_length, parser.error_source);
        // UNI-BUILD: else-if (encoding != UTF-8 entry) is false: the source
        // encoding is that very entry.
        }
    }

    if (modifier !== "n" && !pm_regexp_validate_hex_escapes(parser.hex_escape_buffer)) {
        pm_regexp_encoding_error(parser, PM_ERR_INVALID_MULTIBYTE_ESCAPE, parser.error_length, parser.error_source);
    }

    return flags;
}

// Validate encoding for a regexp without a modifier and compute the encoding
// flags to set on the node.
function pm_regexp_validate_encoding(parser, ascii_only, flags, error_source, error_source_length) {
    parser.error_source = error_source;
    parser.error_length = error_source_length;

    // Invalid multibyte characters suppress further validation.
    // UNI-BUILD: those errors can never be emitted here, so this flag stays
    // false; the check is kept for shape.
    if (parser.has_invalid_multibyte) {
        return flags;
    }

    if (parser.invalid_unicode_range) {
        pm_regexp_encoding_error(parser, PM_ERR_REGEXP_INVALID_UNICODE_RANGE, error_source_length, error_source);
        return flags;
    }

    // Check modifier flags first.
    if (flags & PM_REGULAR_EXPRESSION_FLAGS_ASCII_8BIT) {
        return pm_regexp_validate_encoding_modifier(parser, ascii_only, flags, "n");
    }
    if (flags & PM_REGULAR_EXPRESSION_FLAGS_UTF_8) {
        return pm_regexp_validate_encoding_modifier(parser, ascii_only, flags, "u");
    }
    if (flags & PM_REGULAR_EXPRESSION_FLAGS_EUC_JP) {
        return pm_regexp_validate_encoding_modifier(parser, ascii_only, flags, "e");
    }
    if (flags & PM_REGULAR_EXPRESSION_FLAGS_WINDOWS_31J) {
        return pm_regexp_validate_encoding_modifier(parser, ascii_only, flags, "s");
    }

    // UNI-BUILD: non-ASCII literals in a US-ASCII *source* (per-byte errors)
    // can never occur, dropped with the US-ASCII arm.

    // ASCII-only regexps get downgraded to US-ASCII, unless property escapes
    // force UTF-8.
    if (ascii_only) {
        if (parser.has_property_escape) {
            return PM_REGULAR_EXPRESSION_FLAGS_FORCED_UTF8_ENCODING;
        }
        return PM_REGULAR_EXPRESSION_FLAGS_FORCED_US_ASCII_ENCODING;
    }

    // Check explicit encoding from escape sequences.
    if (parser.explicit_encoding !== null) {
        // Mixed unicode + hex escapes without modifier.
        // UNI-BUILD: `parser.encoding != PM_ENCODING_UTF_8_ENTRY` is false
        // (the source encoding is that very entry), so C's mixed-escape arm
        // above is dropped; and since an explicit encoding is always set to
        // `parser.encoding` (hex) or the UTF-8 entry (\u), the UTF-8 arm
        // below always runs - C's US-ASCII FORCED_BINARY and plain-else arms
        // are unreachable here.
        if (!pm_regexp_validate_hex_escapes(parser.hex_escape_buffer)) {
            pm_regexp_encoding_error(parser, PM_ERR_INVALID_MULTIBYTE_ESCAPE, error_source_length, error_source);
        }

        return PM_REGULAR_EXPRESSION_FLAGS_FORCED_UTF8_ENCODING;
    }

    return 0;
}

// New regexp-parser state (C's pm_regexp_parser_t initialization). `source`
// is the JS string being scanned; `base` is its offset within parser.source
// when it is a shared view of the source (C's pointers did that implicitly).
function pm_regexp_parser_state(parser, source, start, end, extended_mode, shared, base, node_start, node_end) {
    return {
        parser,
        source,
        start,
        cursor: start,
        end,
        extended_mode,
        encoding_changed: parser != null ? parser.encoding_changed : false,
        encoding: parser != null ? parser.encoding : null,
        name_callback: null,
        name_data: null,
        shared,
        base,
        node_start,
        node_end,
        has_unicode_escape: false,
        has_hex_escape: false,
        last_escape_was_unicode: false,
        explicit_encoding: null,
        has_property_escape: false,
        has_unicode_property_escape: false,
        property_name: null,
        property_name_length: 0,
        unicode_property_name: null,
        unicode_property_name_length: 0,
        non_ascii_literal_count: 0,
        invalid_unicode_range: false,
        hex_escape_buffer: [],
        hex_group_active: false,
        has_invalid_multibyte: false,
    };
}

/**
 * Parse a regular expression, validate its encoding, and optionally extract
 * named capture groups. Encoding validation walks the raw source (content_loc)
 * to distinguish escape-produced bytes from literal bytes. Named capture
 * extraction walks the unescaped content since escape sequences in group names
 * (e.g., line continuations) have already been processed by the lexer.
 * Returns the encoding flags to set on the node.
 */
export function pm_regexp_parse(parser, node, name_callback, name_data) {
    const extended_mode = PM_NODE_FLAG_P(node, PM_REGULAR_EXPRESSION_FLAGS_EXTENDED);

    // First pass: walk raw source for encoding validation (no name extraction).
    const regexp_parser = pm_regexp_parser_state(
        parser, parser.source, node.content_loc.start, node.content_loc.end,
        extended_mode, true, 0, node.location.start, node.location.end
    );

    pm_regexp_parse_pattern_guarded(regexp_parser);

    // Compute ascii_only from the regexp parser's tracked state. We cannot
    // use node->unescaped for this because regexp unescaped content preserves
    // escape text (e.g., \x80 is 4 ASCII chars), not the binary values.
    const ascii_only = !regexp_parser.has_hex_escape && !regexp_parser.has_unicode_escape && regexp_parser.non_ascii_literal_count === 0;
    // Use the unescaped content for error messages to match CRuby's format,
    // where Ruby escapes like \M-\C-? are resolved to bytes but regexp escapes
    // like \u{80} are preserved as text.
    const error_source = node.unescaped || "";
    const flags = pm_regexp_validate_encoding(regexp_parser, ascii_only, node.flags, error_source, error_source.length);

    // Second pass: walk unescaped content for named capture extraction.
    if (name_callback != null) {
        // C checks `unescaped.type == PM_STRING_SHARED`; the lexer records
        // the same distinction on the node (string primitives cannot carry tags).
        const shared = node.unescaped_shared === true;
        const name_parser = pm_regexp_parser_state(
            parser, error_source, 0, error_source.length,
            extended_mode, shared, shared ? node.content_loc.start : 0,
            node.location.start, node.location.end
        );
        name_parser.name_callback = name_callback;
        name_parser.name_data = name_data;
        pm_regexp_parse_pattern_guarded(name_parser);
    }

    return flags;
}

/**
 * Parse a regular expression for named capture groups only. This is used for
 * the =~ operator with interpolated regexp literals where we don't have a
 * RegularExpressionNode to validate. No encoding validation is performed.
 *
 * UNI-BUILD: C sets node_start/node_end to the arena buffer holding the
 * joined content, which would compute nonsense error locations from pointer
 * differences; this port keeps taking the receiver node's location from the
 * caller (what the pre-2.1 error callback used).
 */
export function pm_regexp_parse_named_captures(parser, source, size, shared, extended_mode, name_callback, name_data, error_start, error_end) {
    const regexp_parser = pm_regexp_parser_state(
        parser, source || "", 0, size,
        extended_mode, shared, 0, error_start, error_end
    );
    regexp_parser.name_callback = name_callback;
    regexp_parser.name_data = name_data;

    pm_regexp_parse_pattern_guarded(regexp_parser);
}
