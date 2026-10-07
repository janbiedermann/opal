// Token-type translation for @opal/parser (hand-maintained beside the
// committed token_type.mjs). Envelopes spell token types as names
// ("PM_TOKEN_PLUS"); @opal/parser/ast carries the numbers.

/** The grammar name of a token id ("PLUS"); "" for an unknown id. */
export function pm_token_type_name(tokenType: number): string;

/** prism's human form ("'+'" for PLUS); "" for an unknown id. */
export function pm_token_type_human(tokenType: number): string;
