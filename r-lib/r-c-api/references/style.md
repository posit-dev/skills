# C style for R packages

Two dialects exist in r-lib code, and they are not interchangeable within one
package. Pick by the rule in the next section, then follow that half of this
file.

## Pick a dialect

**Match the package you are editing.** That overrides everything below: a file
that uses `KEEP()`/`FREE()` should not gain `PROTECT()`, and a plain-C file
should not gain `r_obj*`. Read two or three neighbouring files before writing.

**For a new package, use plain C.** That is the recommendation, and it is what
this file leads with:

- It is what `cli` uses, what most CRAN C looks like, what every Writing R
  Extensions example shows, and what rchk's reports are written in terms of. A
  contributor or an agent can read it without a dialect translation table.
- Nothing is vendored: no ~16k lines of `src/rlang/` to keep in sync, no
  `Makevars` include paths, no unity-build plumbing.
- It composes with old-R support: the handful of version guards you need
  (`r-version-compat.md`) are yours and stay small.

**Use the rlang/vctrs dialect** (the second half of this file) when at least one
of these is true:

- the package is vctrs/rlang-adjacent: it manipulates vctrs types, or wants
  classed rlang conditions raised from C (`r_abort()`, `r_stop_internal()`
  instead of `Rf_error()`);
- you are writing a *lot* of C and want `KEEP`/`FREE`, dynamic arrays, an
  xxhash dictionary and "shelter" structs that own R objects;
- you are contributing to rlang, vctrs or sparsevctrs, where the dialect is the
  house style;
- you have an old `Depends: R` floor *and* a lot of C: the rlang C library
  already carries the version polyfills (`ANY_ATTRIB`, `CLEAR_ATTRIB`,
  `R_mapAttrib`, `VECTOR_PTR_RO`), which you would otherwise hand-write.

Both dialects are R C; neither is "the r-lib style". rlang and vctrs are written
in the first, cli and most of the ecosystem in the second.

---

# Plain C (recommended default)

Also called the cli dialect, because `cli` is the largest r-lib package written
this way.

## Layout and headers

```c
/* src/pkg.h — one project header */
#ifndef PKG_H
#define PKG_H

#define R_NO_REMAP

#include <R.h>
#include <Rinternals.h>

SEXP ffi_scale(SEXP x, SEXP centre, SEXP scale);

#endif
```

```c
/* src/scale.c */
#include "pkg.h"

#include <R_ext/Utils.h>

static double scale_elt(double x, double centre, double scale);

SEXP ffi_scale(SEXP x, SEXP centre, SEXP scale) {
  ...
}
```

- One `.c` per topic (`scale.c`, `sort.c`, `utils.c`), named after what it does.
- `src/pkg.h` is the umbrella: `R_NO_REMAP`, the R headers, the prototypes of
  the non-static (`.Call`) entry points. Include only `"pkg.h"` from your `.c`
  files and add the few `<R_ext/...>` headers you need where you need them.
- Prototypes of `static` helpers go at the top of the `.c` file (or in a
  same-named internal header if several files share them).
- Include your own headers as `"pkg.h"`; include system headers *before* the R
  headers when a third-party header might define conflicting names.
- Include guards are `#ifndef PKG_H`, never `#pragma once`. No `extern "C"` in a
  C header; C++ consumers wrap the include or ship a `.hpp`.
- No header defines a variable (`int g;` fails to link on modern compilers). No
  globals at all if you can manage it.

## Naming

| Thing | Convention | Example |
|---|---|---|
| `.Call` entry point | `ffi_<name>` (r-lib) or `<pkg>_<name>` | `ffi_scale()`, `pkg_scale()` |
| internal helper | `static`, unprefixed or `<pkg>_`-prefixed | `static double scale_elt(double)` |
| hack behind a macro | leading underscore | `_scale_impl()` |
| data pointer | `px`, `pout`, or `v_x` | `const double *px = REAL_RO(x);` |
| count | `n`, `n_ok`, `n_kept` | `R_xlen_t n_ok = 0;` |
| result | `out` | `SEXP out = PROTECT(...)` |
| macros | `UPPER_CASE` | `CALLDEF`, `PKG_MAX_LEN` |

- `static` on everything that is not an entry point; a non-static symbol is a
  promise to other packages and to the dynamic linker.
- Nothing you define may start with `R_` (that is R's namespace).
- `const` on locals that don't change, and on read-only pointers
  (`const double *px = REAL_RO(x)`).
- Entry points all have one shape, whatever their arity:
  `SEXP ffi_<name>(SEXP x, ...)` — they take and return `SEXP`, and convert to
  C values immediately.

## Entry points and naming the R side

- `.Call` function: `SEXP ffi_thing(SEXP x, SEXP n, SEXP flag)`, returning
  `SEXP` (return `R_NilValue` if there is nothing to return).
- Registered in `src/init.c` (see `package-integration.md`), called in R as
  `.Call(ffi_thing, x, n, flag)`. With `useDynLib(pkg, .registration = TRUE)`
  the registered name becomes a namespace object — no `.fixes` prefix needed.
- A thin R wrapper does validation and user-facing errors where R can do it
  better; the C function checks `TYPEOF()` and errors with a clear message for
  anything a caller could still get wrong.

## Protection

Count protections in a local, protect at creation, release once:

```c
SEXP ffi_thing(SEXP x) {
  R_xlen_t n = XLENGTH(x);
  SEXP out = PROTECT(Rf_allocVector(REALSXP, n));
  SEXP names = PROTECT(Rf_allocVector(STRSXP, n));
  int nprot = 2;

  if (needs_more(x)) {
    SEXP tmp = PROTECT(Rf_coerceVector(x, REALSXP));
    nprot += 1;
    ...
  }

  UNPROTECT(nprot);
  return out;
}
```

- `UNPROTECT(nprot)` at the single exit, never a hand-counted `UNPROTECT(3)`
  that a later edit invalidates. No `goto` needed for protection.
- Protect at **creation**, not at first use. `PROTECT_WITH_INDEX()` /
  `REPROTECT()` when a value is reassigned in a loop.
- Store into a protected container instead of protecting each element.
- Assume every call allocates; no `UNPROTECT()` before `Rf_error()`.
- The full rules are in `memory-and-gc.md` and they apply to both dialects.

## Errors

```c
Rf_error("`x` must be a double vector.");
Rf_errorcall(call, "`n` must be a single positive number, not %0.f.", (double) n);
Rf_warning("NAs introduced by coercion to integer range.");
```

- `Rf_error()` / `Rf_errorcall()` for user-facing errors, `Rf_warningcall()`
  for warnings. One complete sentence, lowercase start, no trailing period,
  backticked argument names, `%s` for interpolated text (never interpolate user
  text into the format string).
- For "this cannot happen", say so explicitly and distinctly:
  `Rf_error("Internal error: unexpected type in `scale_elt()`; please report.")`
- A package that already depends on rlang may raise classed conditions from C by
  evaluating `rlang::abort()`; a plain-C package does not need that. cli exposes
  no error API to C — its C API is progress bars only (`package-integration.md`)
  — so keep user-facing validation in the R wrapper, where `cli_abort()` is one
  line.
- Never `abort()`/`exit()`; `assert()` is compiled out via `NDEBUG`.

## Globals

- Prefer none. If you need one:
  - an installed symbol (`static SEXP sym_x = NULL; if (!sym_x) sym_x =
    Rf_install("x");`) is safe to cache forever — the symbol table is not
    collected;
  - anything else must be `R_PreserveObject()`'d at init and `R_ReleaseObject()`'d
    at unload (and `MARK_NOT_MUTABLE()` if R code can see it);
  - long-lived native state (buffers, handles) belongs behind an external
    pointer with a finalizer, not in a static struct.
- Init that needs the namespace (R-side caches, bound symbols) belongs in a
  `.Call` issued from `.onLoad()`, not in `R_init_<pkg>()`.

## Calling back into R

- Hold the loop in R and cross the boundary once per vector; a C loop that calls
  `Rf_eval()` per element is slower than the R loop.
- When a callback per element is genuinely required: build the call once, reuse
  it, and check interrupts every ~1024 iterations (`R_forceAndCall()` exists
  since R 3.4 for this).
- Look up functions with `Rf_findFun(sym, env)` and cache the symbol.

## Comments and formatting

- 80 columns, 2-space indent, K&R braces on the same line, braces on every
  `if`/`for`/`while` body (the rlang/vctrs rule, and cheap insurance).
- `/* */` is the classic style; `//` is fine in C99 and up. Pick one per package
  and don't mix.
- Declarations at first use (C99) is fine; so is declaring at the top of a
  block — match the file.
- Comment *why*, not what. A protection or ownership decision, a surprising
  invariant, a pointer into R internals all deserve a line; `i++` does not.
  Match the package's policy exactly, though: some projects allow no comments in
  C at all (rray), and an agent adding helpful-looking comments to a
  comment-free codebase is not being helpful.
- Format with a consistent tool if you have one; there is no canonical plain-C
  clang-format in r-lib. Don't reformat unrelated code. (The dialect has an
  enforced config and the opposite rule — see Formatting below.)

---

# The rlang/vctrs dialect

Used by `rlang` and `vctrs`, and by new Posit packages that are vctrs-adjacent
(`sparsevctrs`, `rray`). It is built on a **vendored copy of the rlang C library**
in `src/rlang/`, which supplies the types, macros and helpers below. Never edit
the vendored copy; refresh it from rlang. The vendoring mechanics are in
`package-integration.md`.

## Types and naming

```c
typedef struct SEXPREC r_obj;      /* = SEXP */
typedef R_xlen_t r_ssize;          /* = R_xlen_t */
enum r_type { R_TYPE_null = 0, R_TYPE_symbol = 1, ..., R_TYPE_integer = 13, ... };
```

- `r_obj*` not `SEXP`, `r_ssize` not `int`/`R_xlen_t`, `enum r_type` +
  `r_typeof(x)` not `TYPEOFSXP`.
- Only those three typedefs exist; structs and enums are written out
  (`struct r_lazy`, `enum vctrs_ownership`).
- `.Call` entry points are `ffi_<name>()`, with parameters `ffi_<arg>` so the
  bare name is free for the converted value.
- Worker functions return C types and are named after the operation
  (`vec_rep()`, `obj_check_vector()`); allocators are `r_alloc_*`, constructors
  `r_new_*`, getters/setters `*_get`/`*_poke`.
- Variables: `v_x` for a data pointer, `p_x` for a struct pointer, `n_x` for a
  count, `out` for the result; keyword clashes get a trailing underscore
  (`true_`, `false_`, `class_`).
- Enum constants are `UPPER_PREFIX_lowercase_value`
  (`VCTRS_OWNERSHIP_foreign`, `R_TYPE_integer`).
- Every file-local helper is `static`, with its prototype in
  `src/decl/<file>-decl.h` — a header with **no include guard and no includes**,
  included last by exactly one `.c` file, so the entry point can read top-down.
- Prefer the rlang wrapper over the raw R API: `r_length()` not `Rf_length()`,
  `r_attrib_get()` plus an `r_null` check not `Rf_isArray()`, `r_globals.na_int`
  not `NA_INTEGER`, `r_int_cbegin()`/`r_dbl_cbegin()` then index over
  `INTEGER(x)[i]`.
- `const` on everything that can be: locals, and read-only data pointers.

## Protection

```c
#define KEEP PROTECT
#define FREE UNPROTECT
#define KEEP_N(x, n) (++(*n), KEEP(x))
#define KEEP_HERE PROTECT_WITH_INDEX
#define KEEP_AT REPROTECT
```

- One `KEEP()` per object, at creation; `FREE(n)` at the end; `int n_kept = 0;`
  with `KEEP_N(x, &n_kept)` when protections vary by branch; `KEEP_HERE` /
  `KEEP_AT` when a value is reassigned in a loop.
- Don't keep what a container owns: `r_list_poke(out, i, elt)` after one
  `KEEP(out)`.
- `KEEP(value); // Help rchk` is a recognised comment at spots where a container
  store is invisible to the static checker.

## Errors

- `r_abort("...")`, `r_abort_call(call, "...")`, `r_abort_lazy_call(lazy, "...")`
  for user-facing errors — they evaluate R-level `rlang::abort()`, so errors are
  classed conditions with cli formatting and a backtrace.
- `r_stop_internal()`, `r_stop_unreachable()`, `r_stop_unimplemented_type()`,
  `r_stop_unexpected_type()` for broken invariants; a `switch` on type ends
  `default: r_stop_unimplemented_type(type);`.
- **Lazy error context**: the entry point takes `environment()` as its last
  argument, builds `struct r_lazy error_call = {.x = r_syms.error_call, .env =
  ffi_frame};`, and passes it down; it is only evaluated if something errors.
- `Rf_error()`/`Rf_errorcall()` remain for code that runs before the library is
  initialised (`r_init_library()`).

## Globals and initialisation

```c
static r_obj* msg_call = NULL;

void r_init_library_cnd(void) {
    msg_call = r_parse("message(x)");
    r_preserve(msg_call);          /* R_PreserveObject + MARK_NOT_MUTABLE */
}
```

- Symbols (`r_syms.*`), CHARSXP constants (`r_strs.error`) and namespace
  bindings need no preserving; everything else does.
- Global tables are `struct syms`/`struct strings` pairs in
  `globals.h`/`globals.c`; CHARSXP constants are compared by pointer.
- **Two-stage init**: `R_init_<pkg>()` only registers routines; a `.Call` from
  `.onLoad()` initialises the library, symbols, preserved objects and parsed
  calls. Never touch `r_globals.*` during `R_init_<pkg>()`.
- Calls back into R are built once at init with `r_parse()` and evaluated with
  `r_eval_with_x()` / `r_eval_with_xyz()`, or with mask environments
  (`r_exec_mask_n()`, vctrs' `vctrs_dispatch_n()`) so tracebacks show readable
  calls.

## Shelter objects

A struct that owns several R objects keeps them in one R list (the shelter) and
lives in a raw vector inside that list, so the GC does the accounting and the
caller protects one object:

```c
r_obj* shelter = KEEP(r_alloc_list(2));
r_obj* vec_raw = r_alloc_raw(sizeof(struct r_dyn_array));
r_list_poke(shelter, 0, vec_raw);
r_obj* vec_data = r_alloc_vector(type, capacity);
r_list_poke(shelter, 1, vec_data);
struct r_dyn_array* p_vec = r_raw_begin(vec_raw);
p_vec->shelter = shelter;
FREE(1);
return p_vec;                     /* caller does KEEP(p_vec->shelter) */
```

## Formatting

Use the config in `templates/clang-format` (from r-lib/rray, tuned over years to
match the layout `air format .` gives the R code in the same package): copy it to
`src/.clang-format`, and in a dialect package run

```bash
clang-format -i src/*.c src/*.h
```

over **all** src files after every C change, not just the changed ones —
formatting that drifts file by file shows up as noise in every later diff. Set
`IndentWidth: 4` if the package follows rlang rather than vctrs/Air.

`rlang/src/.clang-format` is the other enforced r-lib C formatter, and the two
agree except on indent width:

```yaml
IndentWidth: 4
AlignAfterOpenBracket: BlockIndent
BinPackArguments: false
BinPackParameters: false
InsertBraces: true
PointerAlignment: Left          # r_obj* x
SpaceAfterCStyleCast: true
SortIncludes: Never
BreakBeforeTernaryOperators: true
```

- 80 columns, 4-space indent in rlang, 2-space in vctrs and rray; `case` labels
  not indented; closing `)` of a wrapped parameter list on its own line.
- `//` comments in rlang and vctrs (`/* */` in cli).
- C99+ is assumed: `<stdbool.h>`, designated initialisers, declarations at first
  use, `static inline`, `__VA_ARGS__`. Avoid `true`/`false`/`bool` as identifiers
  because R compiles as C23 from 4.5.0.
- R code next to the C is formatted with `air` (`air format .`).

---

## What neither dialect does

| Never | Instead |
|---|---|
| `USE_RINTERNALS`; writing through `DATAPTR` | the accessors, `*_PTR_RO` for reads |
| `Rf_length()` / `int` indices | `XLENGTH()`/`r_length()`, `R_xlen_t`/`r_ssize` |
| `INTEGER(x)[i]` in a loop | hoist a pointer |
| `memcpy` with a zero-length data pointer | guard `if (n > 0)` |
| `PROTECT` inside an unbounded loop | `PROTECT_WITH_INDEX`/`KEEP_HERE` |
| an unprotected static `SEXP` | a symbol, or preserve at init |
| `malloc`/`R_Calloc` for scratch | `R_alloc()` |
| editing a vendored `src/rlang/` | refresh it from rlang |
| mixing `PROTECT` and `KEEP`, `SEXP` and `r_obj*` in one file | follow the file |

## Don't invent convention

The most common failure when writing C for an r-lib package is introducing a
third style. Read the nearest code first and match it. If the package has no C
yet, write plain C from the first half of this file and keep it boring.
