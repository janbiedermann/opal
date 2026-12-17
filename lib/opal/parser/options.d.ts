// The options struct of @opal/parser: a plain object (a POJO), filled either
// by writing the documented keys directly or through the pm_options_* setters
// (the faithful door: version strings and command_line letters go through the
// setters, and scopes carries locals_count bookkeeping the setters maintain).
// Hand-maintained beside options.mjs (the .mjs is not generated).

/** A scope: the locals surrounding the fragment being parsed (eval semantics). */
export interface OptionsScope {
  locals_count?: number;
  locals?: string[];
  forwarding?: number;
  [key: string]: unknown;
}

/**
 * The parse-options POJO. pm_parser_init reads these keys as-is; a `version`
 * here must be the numeric PM_OPTIONS_VERSION_* value (a string is silently
 * ignored - use pm_options_version_set for strings). `scopes` is set through
 * pm_options_scopes_init/p/pm_options_scope_init, not by hand.
 */
export interface Options {
  filepath?: string;
  encoding?: string;
  line?: number;
  encoding_locked?: boolean;
  frozen_string_literal?: number;
  command_line?: number;
  version?: number;
  partial_script?: boolean;
  main_script?: boolean;
  scopes_count?: number;
  scopes?: OptionsScope[];
  [key: string]: unknown;
}

export const PM_OPTIONS_FROZEN_STRING_LITERAL_DISABLED: -1;
export const PM_OPTIONS_FROZEN_STRING_LITERAL_UNSET: 0;
export const PM_OPTIONS_FROZEN_STRING_LITERAL_ENABLED: 1;

export const PM_OPTIONS_SCOPE_FORWARDING_NONE: 0x0;
export const PM_OPTIONS_SCOPE_FORWARDING_POSITIONALS: 0x1;
export const PM_OPTIONS_SCOPE_FORWARDING_KEYWORDS: 0x2;
export const PM_OPTIONS_SCOPE_FORWARDING_BLOCK: 0x4;
export const PM_OPTIONS_SCOPE_FORWARDING_ALL: 0x8;

export const PM_OPTIONS_VERSION_UNSET: 0;
export const PM_OPTIONS_VERSION_CRUBY_3_3: 1;
export const PM_OPTIONS_VERSION_CRUBY_3_4: 2;
export const PM_OPTIONS_VERSION_CRUBY_3_5: 3;
export const PM_OPTIONS_VERSION_CRUBY_4_0: 3;
export const PM_OPTIONS_VERSION_CRUBY_4_1: 4;
export const PM_OPTIONS_VERSION_LATEST: 4;

export const PM_OPTIONS_COMMAND_LINE_A: number;
export const PM_OPTIONS_COMMAND_LINE_E: number;
export const PM_OPTIONS_COMMAND_LINE_L: number;
export const PM_OPTIONS_COMMAND_LINE_N: number;
export const PM_OPTIONS_COMMAND_LINE_P: number;
export const PM_OPTIONS_COMMAND_LINE_X: number;

export function pm_options_filepath_set(options: Options, filepath: string): void;
export function pm_options_encoding_set(options: Options, encoding: string): void;
export function pm_options_line_set(options: Options, line: number): void;
export function pm_options_frozen_string_literal_set(
  options: Options,
  frozen_string_literal: boolean,
): void;
/** true when the string is a supported grammar version ("3.4", "4.1", "latest"). */
export function pm_options_version_set(options: Options, version: string, length: number): boolean;
export function pm_options_main_script_set(options: Options, main_script: boolean): void;
export function pm_options_partial_script_set(options: Options, partial_script: boolean): void;
/** Accepts a numeric bitmask or CRuby-style flag letters ("np"). */
export function pm_options_command_line_set(
  options: Options,
  command_line: number | string,
): void;
export function pm_options_scopes_init(options: Options, scopes_count: number): void;
export function pm_options_scope_get(options: Options, index: number): OptionsScope;
export function pm_options_scope_init(scope: OptionsScope, locals_count: number): void;
/** The locals slots start as placeholder structs; callers write plain strings. */
export function pm_options_scope_local_get(scope: OptionsScope, index: number): unknown;
export function pm_options_scope_forwarding_set(scope: OptionsScope, forwarding: number): void;
