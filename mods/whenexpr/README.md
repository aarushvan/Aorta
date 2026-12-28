# aorta.whenexpr

VS Code `when` clause (context key expression) parser and evaluator: logical operators with
VS Code's precedence, typed context keys, equality, numeric comparisons, regex matching,
`in` / `not in`, list literals, platform keys and parse errors with offsets. Pure Blood, no UI,
no file access and no capabilities.

Files: `package.blood` (`aorta.whenexpr`, caps none, depends on the vendored `regex`
package for `=~` / `!~`), `whenexpr.blood` (code and tests), `README.md`.

Performance notes: tokens and AST nodes store byte spans into `WhenExpr.source` instead of
owning a string per token/node; compiled regex matchers live in a shared `WhenExpr` table (not
inline in every node); and nodes cache each context key's hash so evaluation probes the context
map without recloning/rehashing keys. Scalar, equality, numeric and membership evaluations
allocate nothing; parsing a 128-term clause does not allocate per key.

## Public API (namespace `aorta.whenexpr`)

Types:
- `Value { Bool(bool), Number(f64), Text(str), List(Vec<Value>), Set(Vec<str>) }` (Eq)
  - `Bool`, `Number`, `Text`: scalars.
  - `List`: array-like membership for `in` / `not in` (strict typed equality).
  - `Set`: object-like membership for `in` / `not in` (the key's text must be one of the keys).
- `Issue { offset: u64, message: str }` (Eq) — `offset` is a byte offset into the clause text.
- `WhenExpr { valid: bool, empty: bool, source: str, errors: Vec<Issue>, priv ... }`
  - `valid == false`: malformed or unsupported; evaluates false and never traps.
  - `empty == true`: empty or whitespace-only text; evaluates true (a missing `when`).
  - `errors` holds the first problem when invalid.
- `Context { priv values: Map<str, Value> }` — context keys; unset keys are absent and false.

Parsing and evaluation:
- `parse_when(text: str) -> WhenExpr` — never fails or traps.
- `WhenExpr.eval(w: WhenExpr, ctx: Context) -> bool` — invalid is false, empty is true; `&&` and `||` short-circuit left to right.
- `WhenExpr.keys(w: WhenExpr) -> Vec<str>` — context keys the clause reads, in first-seen order, deduplicated; includes the source key of `key in source`, excludes literal list items. Empty for invalid or empty clauses.
- `check(text: str, ctx: Context) -> bool` — `parse_when(text).eval(ctx)` in one call (parses every time; use it for one-off checks, keep a `WhenExpr` for shortcuts that are evaluated repeatedly).

Context keys:
- `Context.new() -> Context`
- `Context.set(mut c: Context, name: str, value: str)` — text value.
- `Context.set_bool(mut c: Context, name: str, value: bool)`
- `Context.set_number(mut c: Context, name: str, value: f64)`
- `Context.set_list(mut c: Context, name: str, items: [str])` — list of text values.
- `Context.set_members(mut c: Context, name: str, keys: [str])` — object-style key set.
- `Context.set_value(mut c: Context, name: str, value: Value)` — any typed value.
- `Context.get(c: Context, name: str) -> Option<Value>`
- `Context.remove(mut c: Context, name: str) -> Option<Value>`
- `Context.truthy(c: Context, name: str) -> bool`
- `Context.for_platform(is_mac: bool, is_windows: bool, is_linux: bool) -> Context` — seeds `isMac`, `isWindows`, `isLinux`, `isWeb`, `isChromeOS`, `isMacNative`, `isEdge`, `isFirefox`, `isChrome`, `isSafari`.

Values:
- `Value.truthy(v: Value) -> bool`
- `Value.as_text(v: Value) -> Option<str>` — text form used by `in [...]`, regex matching and diagnostics; `List` joins scalar items with `,`, `Set` has none.

## Language and semantics

Grammar, lowest to highest precedence (matching VS Code's `contextkey` parser):

```
or      := and ( '||' and )*
and     := term ( '&&' term )*
term    := '!' ( KEY | 'true' | 'false' | '(' or ')' ) | primary
primary := 'true' | 'false' | '(' or ')' | KEY [ comparison ]
comparison := '=~' /regex/flags
            | '!~' /regex/flags                 (Aorta extension)
            | 'not' 'in' rhs | 'in' rhs
            | ('==' | '!=' | '===' | '!==' | '<' | '<=' | '>' | '>=') value
value   := KEY-word | 'true' | 'false' | 'in' | 'quoted string' | (missing = "")
rhs     := value | '[' value ( ',' value )* ']'  (list literal is a Aorta extension)
```

- **Precedence**: `!` binds tighter than `&&`, which binds tighter than `||`; parentheses group.
  `a || b && c` is `a || (b && c)`. As in VS Code, `!` applies to a key, `true`, `false` or a
  parenthesized expression only: `!a && b` is `(!a) && b`, `!(a || b) && c` is `(!(a || b)) && c`,
  and `!a == b` is a parse error (write `!(a == b)`).
- **Truthiness** (bare key): missing is false; `Bool` is itself; `Number` is false for 0 and NaN;
  `Text` is false only when empty (`"false"` and `"0"` are **true**, JavaScript rules); `List`
  and `Set` are always true, even empty.
- **Equality** `==`, `!=`, `===`, `!==` (`===`/`!==` behave like `==`/`!=`):
  - Unquoted `true` / `false` test truthiness: `key == true` is `key`, `key == false` is `!key`,
    `key != true` is `!key`, `key != false` is `key`. Quoted `'true'` / `'false'` compare as text.
  - Otherwise the right side is text compared loosely like JavaScript: `Text` compares as text;
    `Number 5` equals `5`, `'5'`, `5.0`, `05`; `Bool true` equals `'1'` and `false` equals `''`.
    `Bool true` does not equal `'true'`. Composite values never equal text.
  - A missing key is unequal to every value, including `''`. `key == ` (nothing after the
    operator) means `key == ''`.
- **Numeric comparisons** `<`, `<=`, `>`, `>=`: the right side must have a numeric prefix
  (decimal, optional sign/fraction/exponent); otherwise the comparison is always false. The left
  side is a `Number`, or text with a numeric prefix (`"12 files"` is 12, like `parseFloat`);
  booleans, lists, sets and missing keys are always false. `foo<1` has no space, so `<` is part
  of the key name `foo<1`; `foo < 1` compares (space after the operator is optional).
- **Regex** `=~ /pattern/flags` (and `!~`, a Aorta extension; VS Code writes
  `!(key =~ /re/)`): unanchored search (`RegExp.test`), flags `i`, `m`, `s` are honored; `g`, `y`
  and `u` are accepted and ignored (matching is always Unicode-aware). A scalar value is
  stringified for matching (`42` tests `"42"`, `true` tests `"true"`, a scalar list joins with
  `,`); a missing key or a `Set` never matches. Invalid or unsupported regex patterns make the
  whole clause invalid. Patterns are compiled by the vendored `regex` package once at parse time; evaluation reuses
  the compiled matcher against the current context value.
- **`in` / `not in` with a context key** (`lang in supportedLanguages`): the right side names
  another context key. `List` checks strict typed membership (Number 5 is not Text "5"); `Set`
  checks whether the key's text value is one of the set's keys; any other or missing container,
  or a missing left key, is not a member (`not in` is the negation). This follows VS Code.
- **`in` / `not in` with a list literal** (`lang in [rust, 'go lang']`, Aorta extension kept
  for compatibility with `mods/bindings`): compares the key's text form with each item; a missing
  key is never in the list. Trailing commas and `[]` are accepted.
- **Words and quoting**: bare keys/values may contain letters (including non-ASCII), digits, `_`,
  `.`, `-`, `/`, `\`, `:`, `*`, `?`, `+`, `^`, `#`, `@`, `;`, `"`, `%`, `$`, `<`, `>`. Unquoted
  paths such as `/users/alice/project/src` work as values. Single-quoted strings are raw text up
  to the next `'` (no escape sequences, like VS Code's scanner); double quotes are ordinary word
  characters. `<` and `>` are operator tokens only at the start of a token; `[`, `]` and `,` are
  always list punctuation.
- **Platform keys** are not hardcoded: `Context.for_platform` seeds them, and any key can be
  overridden afterwards (useful for tests and simulations).
- **Errors**: `parse_when` never traps. On the first problem `valid` is false, `errors` has one
  `Issue { offset, message }`, and `eval` is false. Empty or whitespace (including NBSP-only)
  text is valid and always true.

## App wiring (no app files were changed)

State: keep a `aorta.whenexpr.Context` (`keys`) and one `WhenExpr` per shortcut / menu entry
(parse once when keybindings load). `Context` holds a `Map<str, Value>`; `Value`, `Issue`,
`WhenExpr` (nodes are `str`, `f64`, `u64`, `Vec`, `Option`) hold only plain owned data with no
views, closures, function pointers, linear handles or FFI. All of them meet `std.Storable` and
fit the `S` type of `ui.app.Runner.next`. No linear handle lives outside it.

Startup (once, when the profile/keybindings load):
```blood
s.keys = aorta.whenexpr.Context.for_platform(is_mac, is_windows, is_linux)
s.when_cut = aorta.whenexpr.parse_when("editorTextFocus && !inQuickOpen")
// For keybindings alongside mods/bindings: for each binding's when_text,
// s.binding_when.push(aorta.whenexpr.parse_when(when_text)) and report
// expr.errors[0].message with expr.errors[0].offset when !expr.valid.
```

Each frame (or whenever the UI focus/state that clauses mention changes): update only the keys
you need with `s.keys.set_bool("editorTextFocus", ...)`, `s.keys.set("editorLangId", "rust")`,
`s.keys.set_number("workspaceFolderCount", n)`, `s.keys.set_list("supportedLanguages", [...])`
or `s.keys.set_members("ext.supportedFolders", [...])`. To know which keys a set of clauses
reads, collect `aorta.whenexpr.WhenExpr.keys(expr)`. No drawing or per-frame call is required
by this module itself.

On input (before dispatching a shortcut, menu item or command enablement):
```blood
if s.when_cut.eval(s.keys) {
    // run the command
}
// or for a one-off clause:
if aorta.whenexpr.check("editorLangId in supportedLanguages", s.keys) { /* enabled */ }
```
When a clause is invalid and its action needs to be reported, use `expr.valid` and
`expr.errors[0]`: `{ offset, message }`.

On exit: **no call**. Dropping the context and parsed clauses frees everything; no processes,
windows or files are opened.

## Known gaps

- Regex evaluation uses the vendored `regex` package rather than JavaScript RegExp: lookahead /
  lookbehind / backreferences and other constructs it refuses make the clause invalid; JS
  replacement/exec details, `u` flag semantics and number-to-string edge cases (`Infinity`, huge
  exponents) differ. Each `key =~ /re/` evaluation runs the precompiled matcher; cache the boolean result per
  context change if a clause is hot.
- `in` on a `List` does not do VS Code's Windows case-insensitive `file:///` URI comparison, and
  the left value must be a scalar (`List`/`Set` items are not recursively compared).
- `in` / `not in` with a list literal and the `!~` operator are Aorta extensions not accepted by
  VS Code. VS Code's `in` only takes another context key's name.
- `[`, `]` and `,` are list punctuation at token start, so bare context key names containing them
  (for example `foo[0]`) are not supported.
- Single-quoted strings have no escape sequences; double-quoted strings are not string delimiters.
  Numeric parsing covers decimal digits with optional sign, fraction and exponent; `Infinity`,
  hex/octal/binary, and `"1_000"` are not numbers (JavaScript `Number`/`parseFloat` accept some of
  these).
- `Match` / `=~` against non-string context values follows `RegExp.test` stringification for
  scalars and scalar lists; an absent key is treated as never matching (VS Code tests the string
  `"undefined"`). `Set` values never match.
- No context key is computed or validated here; the app supplies all values, and platform keys
  come from `Context.for_platform` rather than built-in constants.
- `WhenExpr` stores the original source text and `errors`; there is no serializer back to text.

## Test command and real output

From `Aorta`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane whenexpr check mods/whenexpr
ok: check

powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane whenexpr test mods/whenexpr --engine native
ok listed=0 picked=13 executed=13 passed=13 failed=0 skipped=0 refused=0
```

The 20 tests cover: logical precedence, grouping, `!` and constants; typed context values and
truthiness, `get` / `remove`; equality, inequality and loose scalar comparison; numeric
comparisons and whitespace-sensitive `<` / `>` keys; regex matching, flags, `!~`, ignored `g`/`y`
and invalid patterns; `in` / `not in` over typed lists, sets and list literals; platform keys and
overrides; empty/whitespace clauses; 25 malformed clauses with offsets and messages; `keys()`
collection; keyword values, unquoted paths and dotted keys; mixed clauses; `Value` helpers and
`check`; zero-allocation evaluation, bounded-allocation parsing of large clauses and cached-hash
lookup in a crowded context.
