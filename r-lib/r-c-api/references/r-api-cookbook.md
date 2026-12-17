# R C API cookbook

Recipes for the R side of the boundary: entry points, type checks, vectors,
strings, lists, calling back into R, errors, interrupts, RNG, printing.

Source: Writing R Extensions §5.9–§5.16 and §6 (see the section map at the end).

## The header preamble

Every `.c` file in `src/` starts the same way:

```c
#define R_NO_REMAP
#include <R.h>
#include <Rinternals.h>
```

- `R_NO_REMAP` removes the short aliases (`length`, `error`, `install`, ...) so
  every R call must be written with its `Rf_` prefix. From R 4.5.0 it is defined
  automatically for C++; define it yourself in C. Guard it with
  `#ifndef R_NO_REMAP` if a header might also define it.
- Include system and third-party headers **before** the R headers, or use
  `R_NO_REMAP`; some R headers cannot be included inside `extern "C" { }`.
- Other headers as needed: `<R_ext/Rdynload.h>` (registration),
  `<R_ext/Utils.h>` (interrupts), `<R_ext/Random.h>` (RNG),
  `<R_ext/Print.h>` (`Rprintf`), `<R_ext/Visibility.h>`, `<Rversion.h>` (for
  `R_VERSION >= R_Version(4, 5, 0)` guards — `R.h` does not include it).
- Never define `USE_RINTERNALS`; it does nothing in current R.
- Use only documented API entry points. Anything in `Rinternals.h` that R CMD
  check flags as non-API can change or disappear without notice.

## Entry points

```c
/* src/scale.c */
SEXP ffi_scale(SEXP x, SEXP centre, SEXP scale) {
  ...
}
```

```r
# R/scale.R
scale_c <- function(x, centre = NA_real_, scale = NA_real_) {
  .Call(ffi_scale, x, as.double(centre), as.double(scale))
}
```

Entry points are named `ffi_<thing>()` in r-lib packages, and
`useDynLib(pkg, .registration = TRUE)` binds each registered name as a
namespace object, so the R side calls `.Call(ffi_scale, ...)`. Other packages
(and base R) use the `.fixes = "C_"` prefix instead; see
`package-integration.md`.

- `.Call` passes up to 65 arguments, **does not copy them**, does no coercion,
  and does no `NA` checking. `NA`/`NaN`/`Inf` and any type can arrive.
- Return `R_NilValue` for "nothing"; `NULL` is not a `SEXP` you can return.
- `.Call` is what packages use. `.C()` copies both ways, has a fixed type table
  and cannot touch `Rinternals.h`; r-lib packages do not add new `.C` code.
  `.External()` is for a variable number of arguments (first element of `args`
  is the routine name; skip it with `CDR(args)`) and is rarely needed — a
  `list(...)` argument to `.Call` is usually clearer.
- Validate in the R wrapper where you can (class, type, length, recycling) and
  assume the C code's contract inside. But still check `TYPEOF` for anything a
  caller could get wrong, and error with a clear message.

## Types

| `SEXPTYPE` | R type | Element accessor |
|---|---|---|
| `REALSXP` | double | `REAL(x)` |
| `INTSXP` | integer | `INTEGER(x)` |
| `LGLSXP` | logical | `LOGICAL(x)` |
| `CPLXSXP` | complex | `COMPLEX(x)` |
| `STRSXP` | character | `STRING_ELT(x, i)` |
| `VECSXP` | list | `VECTOR_ELT(x, i)` |
| `LISTSXP` | pairlist | `CAR`/`CDR` |
| `NILSXP` | `NULL` | — |
| `SYMSXP`, `CLOSXP`, `ENVSXP`, `EXTPTRSXP`, `LANGSXP` | symbol, closure, environment, external pointer, call | — |

Check the type before using it; accessors are checked and will error with a
message you did not write:

```c
if (TYPEOF(x) != REALSXP) {
  Rf_error("`x` must be a double vector.");
}
```

**Default to `TYPEOF(x) == REALSXP`.** The `Rf_is*()` family (`Rf_isReal`,
`Rf_isInteger`, `Rf_isLogical`, `Rf_isString`, `Rf_isNull`, `Rf_isEnvironment`,
`Rf_isFunction`, `Rf_isSymbol`, `Rf_isFactor`, `Rf_isDataFrame` (R ≥ 4.5.0)) is
old and incomplete — there is no `Rf_is*()` for `RAWSXP` or `VECSXP`, and some
of them answer "can this be coerced to" rather than "is this". If you use them,
these diverge from the R-level predicates:

- `Rf_isNewList()` is "is a `VECSXP`"; `Rf_isList()` is about pairlists. But
  `Rf_isNewList(R_NilValue)` is true where `is.list(NULL)` is false, and
  `Rf_isVectorAtomic(R_NilValue)` is false where `is.atomic(NULL)` is true. When
  the C check has to match an R wrapper's, test `TYPEOF()`.
- `Rf_isVector()` ignores attributes and is true for lists and expressions.
- `Rf_isInteger()` and `Rf_isNumber()` are both **false** for factors — it is
  `TYPEOF(x) == INTSXP`, not `Rf_isInteger()`, that is true. Factors are
  `INTSXP`, `INTEGER(x)` gives the codes, `Rf_asCharacterFactor()` the labels,
  and `Rf_isFactor()` tests for one.

Coercion: `Rf_coerceVector(x, REALSXP)` does not dispatch on class (unlike
`as.numeric()`) and allocates, so protect the result. It signals an R error when
the two types are not coercible — there is no failure value to check. Prefer
coercing in the R wrapper, which can use S3 methods and give a good error
message.

For error messages, name the offending type with `Rf_type2char(TYPEOF(x))`
(`Rf_type2str()`, `Rf_type2rstr()` when you need a `CHARSXP`/`STRSXP`) instead of
a hand-maintained `switch`.

Scalar extraction: `Rf_asInteger()`, `Rf_asReal()`, `Rf_asLogical()`,
`Rf_asChar()` (returns a `CHARSXP`). All read only the first
element. `Rf_asLogical()` returns `NA_LOGICAL` for `NA` **and** for a failed
coercion, and `NA_LOGICAL` is a non-zero `int`, so `if (Rf_asLogical(x))` is
true for `NA`:

```c
int flag = Rf_asLogical(x);
if (flag == NA_LOGICAL) { Rf_error("`flag` must be TRUE or FALSE."); }
```

`Rboolean`/`TRUE`/`FALSE` are C enum values, not `SEXP`s, and cannot represent
`NA`. Logical vector elements are `int`: compare against `NA_LOGICAL` first, then
treat any non-zero value as true.

Missing values and specials: `NA_INTEGER`, `NA_LOGICAL`, `NA_REAL`, `NA_STRING`;
`ISNA(x)`, `ISNAN(x)`, `R_FINITE(x)`, `R_NaN`, `R_PosInf`, `R_NegInf` for
doubles. These macros apply to `double` only; for integers and strings compare
against the constant. Never use `isfinite()`/`finite()` — use `R_FINITE()`.
`NA_INTEGER` is `INT_MIN`, a value a real integer vector never holds: `-x` or
`abs(x)` on `NA_INTEGER` overflows, so test for `NA` before arithmetic on
integer data that came from R.

## Vectors and lengths

Use `R_xlen_t` for lengths and indices, and `XLENGTH()`/`Rf_xlength()` to read
them. `int` and `LENGTH()` silently limit you to 2^31-1 and overflow on long
vectors. `Rf_allocVector()` takes an `R_xlen_t`.

```c
SEXP out = PROTECT(Rf_allocVector(REALSXP, n));
double *po = REAL(out);
const double *px = REAL_RO(x);
for (R_xlen_t i = 0; i < n; ++i) {
  po[i] = px[i] * 2.0;
}
UNPROTECT(1);
return out;
```

- **Allocate and fill.** There is no amortised growth: compute the size you need,
  allocate once, fill with indexed writes. `Rf_lengthgets()`/`Rf_xlengthgets()`
  allocate a fresh object (use them only when you must grow).
- `Rf_allocVector()` zeroes `VECSXP`, `STRSXP` and expression vectors, and
  leaves numeric/integer/logical/raw/complex vectors **uninitialized** — every
  element must be written.
- Matrices and arrays are **column-major**: element `(i, j)` of an `nrow × ncol`
  matrix is at `i + j * nrow`. Use `Rf_allocMatrix(type, nrow, ncol)` and set
  `dim` with `Rf_dimgets()` or `Rf_setAttrib(x, R_DimSymbol, dim)`.
- `Rf_mkNamed(VECSXP, names)` builds a named list from a `const char *[]`
  terminated by `""`.
- Zero-length vectors: data accessors may return an invalid pointer, so guard
  any bulk copy with `if (n > 0)`.
- `Rf_ScalarLogical()` returns a cached singleton and never allocates — never
  mutate it. The other `Rf_Scalar*()` helpers allocate like any constructor.
- Printing an `R_xlen_t` in a message: its underlying type is platform-specific.
  Cast to `double` and use `%0.f`: `Rf_error("got %0.f rows", (double) n);`
- Sorting: `R_qsort*()` sorts a C array in place and takes **1-based** `i:j`
  bounds; it does not handle `NA`. `R_isort()`/`R_rsort()` sort `NA`s last. None
  of the in-place sorts is stable. `R_orderVector()`/`R_orderVector1()` mirror
  `order()` but fill an `int` array of **0-based** indices — mixing these two
  conventions is an off-by-one bug waiting to happen.

## Strings and encoding

`STRSXP` holds `CHARSXP`s. `STRING_ELT(x, i)` returns a `CHARSXP`;
`CHAR()` on it gives a `const char *`.

- **`CHARSXP`s are read-only and interned.** Never write into `CHAR(s)`, never
  hold a pointer into one across an allocation.
- `NA_STRING` is a `CHARSXP`: test with `STRING_ELT(x, i) == NA_STRING`, not
  `strcmp()`.
- Creating: `Rf_mkChar(s)` (native/`CE_NATIVE`),
  `Rf_mkCharCE(s, CE_UTF8)`, `Rf_mkCharLenCE(s, len, CE_UTF8)` when you have a
  length. `Rf_mkString(s)` gives a length-1 `STRSXP`; `Rf_ScalarString(charsxp)`
  wraps an existing `CHARSXP`.
- **None of the `mkChar*` family nor `Rf_mkString()` accepts `NULL`** — each
  crashes R. Check a C library's possibly-`NULL` return yourself and substitute
  `R_BlankString` or `NA_STRING`.
- **If your C string is UTF-8 and may contain non-ASCII characters, say so**:
  `Rf_mkCharCE(s, CE_UTF8)`. Assuming the native encoding is a portability bug
  (it is UTF-8 on most current systems, not all); that includes `Rf_mkString()`,
  which is native-encoding — write `Rf_ScalarString(Rf_mkCharCE(s, CE_UTF8))`.
- Reading: `Rf_translateCharUTF8(charsxp)` for a UTF-8 `const char *`,
  `Rf_translateChar(charsxp)` for native. Prefer UTF-8 — "a faithful translation
  is almost always possible". Both check whether translation is needed and
  allocate with `R_alloc()`, so in a long loop reclaim with
  `vmaxget()`/`vmaxset()`, and the result is valid only until the `.Call`
  returns — copy anything you keep.
- Re-encoding between arbitrary encodings: `Riconv_open()`/`Riconv()` from
  `<R_ext/Riconv.h>`, usually to UTF-8 (`""` means the native encoding). It
  returns `(size_t) -1` and sets `errno` on failure (`E2BIG` when the output
  buffer is full).
- Only `CE_UTF8` and `CE_LATIN1` are marked on `CHARSXP`s; `Rf_getCharCE()`
  tells you which. `Rf_charIsASCII()`, `Rf_charIsUTF8()`, `Rf_charIsLatin1()`
  (R ≥ 4.5.0) replace the non-API `IS_ASCII`/`IS_UTF8`/`IS_BYTES` macros.
- Comparing to a C literal: `strcmp(Rf_translateCharUTF8(s), "abc") == 0`,
  or compare against an installed symbol for names.
- Parsing numbers: `R_strtod()`/`R_atof()` (locale-independent, unlike `strtod`).

## Lists, attributes, data frames

```c
SEXP out = PROTECT(Rf_allocVector(VECSXP, n));
for (R_xlen_t i = 0; i < n; ++i) {
  SEXP elt = Rf_allocVector(INTSXP, 1);   /* no PROTECT needed: stored below */
  INTEGER(elt)[0] = i;
  SET_VECTOR_ELT(out, i, elt);
}
SEXP names = PROTECT(Rf_allocVector(STRSXP, n));
SET_STRING_ELT(names, i, Rf_mkCharCE("a", CE_UTF8));
Rf_setAttrib(out, R_NamesSymbol, names);
UNPROTECT(2);
```

- `Rf_getAttrib(x, sym)` / `Rf_setAttrib(x, sym, val)`; `R_NamesSymbol`,
  `R_DimSymbol`, `R_DimNamesSymbol`, `R_ClassSymbol`, `R_LevelsSymbol` and
  friends are pre-installed.
- `Rf_getAttrib()` returns a borrowed reference (`PROTECT()` not needed) or
  `R_NilValue` when the attribute is absent — with one exception: reading
  `row.names` from a data frame expands the compact form into a fresh vector,
  which must be protected.
- `R_class()` mirrors `class()` and includes the implicit class of a classless
  object; `Rf_getAttrib(x, R_ClassSymbol)` is the attribute alone.
  `R_nrow()`/`R_ncol()` (R ≥ 4.6.0, *experimental*) may dispatch to a `dim`
  method, so they can allocate and error.
- Copy attributes with `DUPLICATE_ATTRIB(to, from)` (or
  `SHALLOW_DUPLICATE_ATTRIB`); do not hand-copy the pairlist.
- Setting an attribute to `R_NilValue` removes it. `ATTRIB()`, `SET_ATTRIB()`
  and `SET_OBJECT()` are non-API: use `Rf_getAttrib()`, `Rf_setAttrib()`,
  `ANY_ATTRIB()`, `CLEAR_ATTRIB()` (R ≥ 4.5.0).
- Data frames are named lists of equal-length vectors with `names`,
  `row.names` and `class`. Build them at the R level unless profiling says
  otherwise; `Rf_isDataFrame()` tests for one. Set `row.names` in its compact
  form — the length-2 integer vector `c(NA_integer_, -n)` — not a length-`n`
  vector.
- Pairlists (`LISTSXP`, `LANGSXP`) are walked by `CDR`, never indexed:
  `for (SEXP cons = x; cons != R_NilValue; cons = CDR(cons)) { SEXP el = CAR(cons); }`.
  A `CAR` can be `R_MissingArg` (`MISSING(el)` tests it), and `...` is a
  pairlist only when it has arguments — empty, it is `R_MissingArg` itself.
  `Rf_listAppend()` (*experimental*) mutates its `source` in place, so never
  append to a pairlist you did not build yourself.
- Building a call: `Rf_lang2(fn, arg)`, `Rf_lang3(...)`, or `Rf_allocLang(n)`
  and fill with `SETCAR`/`SET_TAG`. Never build calls with `Rf_allocSExp()` +
  `SET_TYPEOF()` (non-API).

## Calling back into R

```c
SEXP call = PROTECT(Rf_lang2(fn, x));
SEXP res = PROTECT(Rf_eval(call, env));
```

- `Rf_eval(expr, env)` allocates, can run arbitrary R code, can error, and can
  be interrupted. Everything you hold must be protected across it, and non-R
  resources must be under `R_UnwindProtect()`.
- **Do not call back into R from a hot inner loop.** Cross the boundary once per
  vector, not once per element. If an R callback is genuinely needed per
  element, keep the C side trivial and let the R side drive.
- Customarily the evaluation environment is passed down from R
  (`environment()` in the wrapper). `R_GetCurrentEnv()` is experimental; do not
  use it.
- Look up a function once, not per call:
  `Rf_findFun(sym, env)` or `Rf_eval(Rf_lang3(R_DoubleColonSymbol, pkg, fun), R_BaseEnv)`;
  `R_getVar(sym, rho, TRUE)` (R ≥ 4.5.0) mirrors `get()`.
- To call with a promise-like argument, `R_forceAndCall(fn, n, env)` mirrors
  `forceAndCall()` (*experimental*: `R CMD check` calls it eapi).
- `Rf_install()` costs a hash lookup — cache symbols in a `static SEXP` (see
  `memory-and-gc.md`). `Rf_installChar()`/`Rf_installTrChar()` take a `CHARSXP`.
  For well-known names use R's pre-installed constants (`R_DotsSymbol`,
  `R_NameSymbol`, `R_ClassSymbol`, `R_DropSymbol`, `R_PackageSymbol`, …) instead
  of installing them again.
- Symbols are interned and never collected: equal symbols are the same pointer
  (compare `sym1 == sym2`, not `strcmp()`), a symbol needs no `PROTECT()`, and
  `PRINTNAME()` is read-only — there is no API to rename a symbol;
  `Rf_install()` the name you want instead.
- Read and write environments with `Rf_defineVar(sym, val, env)` (does not copy)
  and `Rf_setVar`; `R_NewEnv(parent, hash, size)` creates one;
  `R_LockEnvironment()`, `R_EnvironmentIsLocked()` inspect them (*experimental*).
  Delete a binding by defining it as `R_UnboundValue`.
- Environment lookups run arbitrary R code: `R_getVar()` triggers active
  bindings and forces promises, so `PROTECT()` the result and hold no pointers
  across it. It errors on a miss — `R_getVarEx(sym, rho, inherits, R_NilValue)`
  and `R_existsVarInFrame()` are the soft forms. `R_ParentEnv(R_EmptyEnv)`
  returns `R_NilValue` rather than erroring — it does the same for
  `R_NilValue` — so a walk up the parent chain has to stop on
  `env == R_EmptyEnv` itself.
- Closures: `R_ClosureFormals()`, `R_ClosureBody()`, `R_ClosureEnv()`
  (R ≥ 4.5.0); `R_ClosureExpr()` returns the unevaluated body even when the
  closure is byte-compiled, which `R_BytecodeExpr()` detects. Assume a function
  you did not get from `parse()` is compiled: never treat a body as a plain
  language object.
- Parsing from C: `R_ParseVector()` (or `R_ParseString()`, R ≥ 4.3.0) returns an
  `EXPRSXP` plus a `ParseStatus` — check it is `PARSE_OK` before evaluating the
  elements with `Rf_eval()`. `R_ParseEvalString()` parses and evaluates at once.

## Errors and warnings

```c
Rf_error("`x` must have length %0.f, not %0.f.", (double) n, (double) m);
Rf_errorcall(call, "`x` must be a double vector.");   /* blame a specific call */
Rf_errorcall(R_NilValue, "`x` must be a double vector.");   /* show no call */
Rf_warning("NAs introduced by coercion to integer range.");
```

- `printf`-style. **Never** pass a message containing `%` as the format string:
  `Rf_error("%s", msg)`, not `Rf_error(msg)`.
- `Rf_error()` and `Rf_errorcall()` do not return; annotate as such if you wrap
  them. Do not `return` after them and do not `UNPROTECT()` before them (R
  restores the protection stack).
- Style (R-exts §1.7): one complete sentence, no capitalised first word, no
  trailing period, use `%s` for user data, backticks for argument names.
- `Rf_error()` produces a plain `simpleError`. For a **classed condition**
  (rlang-style), call an R-level constructor instead:

  ```c
  SEXP call = PROTECT(Rf_lang4(abort_fn, msg, class, call_arg));
  Rf_eval(call, rlang_ns);   /* longjmps out of your C code */
  ```

  That is how r-lib C code raises classed errors: keep a cached `abort`
  function from the rlang namespace and evaluate a call to it.
- `Rf_warning()` warnings are deferred until the top level; use
  `Rf_warningcall_immediate()` if it must show at once.
- Catching: `R_tryCatchError(fun, data, handler, hdata)` and
  `R_tryCatch(fun, data, classes, handler, hdata, cleanup, cdata)` are the C
  equivalents of `tryCatch()` (they go through the R-level mechanism, so they
  are not free). `R_withCallingErrorHandler()` installs a calling handler
  without calling into R — and is therefore the cheap one in a hot path.
  Low-level: `R_ToplevelExec()`, `R_tryEval()` (returns a `NULL` C pointer on
  error; `R_tryEvalSilent()` also suppresses the message) — both run in a fresh
  top-level context where the caller's handlers are invisible, so an R-level
  `tryCatch()`/`suppressWarnings()` does not see what happens inside.
- For cleanup on both paths, `R_UnwindProtect()`; see `memory-and-gc.md`.
- **cli has no C error API.** cli's only exported C API is its progress bars
  (`<cli/progress.h>`, below); its own C code says as much — "We can't throw a
  condition from C, unfortunately…" — and reaches `cli_abort()` by evaluating a
  call. So a plain-C package that depends on cli still validates in the R
  wrapper (`cli_abort()` there) and uses `Rf_errorcall()` in C for the rest.
  If you want classed rlang conditions from C, vendor the rlang C library and
  call `r_abort()`. Don't hand-roll a cli condition builder in C.

## Interrupts and stack depth

```c
#include <R_ext/Utils.h>

for (R_xlen_t i = 0; i < n; ++i) {
  if ((i & 0xffff) == 0) {
    R_CheckUserInterrupt();
  }
  /* work */
}
```

- Compiled code cannot be interrupted while it runs. Call
  `R_CheckUserInterrupt()` at a sensible cadence in any loop that can run
  longer than a fraction of a second — every 2^k iterations is the usual
  pattern, not every iteration.
- It may not return (it longjmps). Free or guard non-R resources first.
- Never call it from a worker thread.
- `R_CheckStack()` at the top of every recursive C function, or count depth
  yourself and error out. Tail recursion helps only if the compiler optimises
  it. Prefer iterative code over deep recursion: `R_CheckStack()` is not
  available on every platform, so it is a guard, not a fix.
- `Rf_onintr()` is for front-ends and devices, not package code — packages call
  `R_CheckUserInterrupt()`.

## Progress bars from C

cli's progress bars are the one r-lib C API other packages consume. Add
`LinkingTo: cli` and `Imports: cli`, then `#include <cli/progress.h>`:

```c
SEXP ffi_scale_all(SEXP xs) {
  R_xlen_t n = XLENGTH(xs);
  SEXP bar = PROTECT(cli_progress_bar((double) n, NULL));

  for (R_xlen_t i = 0; i < n; ++i) {
    if ((i & 1023) == 0) R_CheckUserInterrupt();
    scale_one(xs, i);
    if (CLI_SHOULD_TICK) cli_progress_set(bar, (double) (i + 1));
  }

  cli_progress_done(bar);
  UNPROTECT(1);
  return R_NilValue;
}
```

- `cli_progress_bar(total, config)` returns an **unprotected** bar env —
  `PROTECT()` it, and call `cli_progress_done(bar)` yourself: a C-created bar is
  not registered in cli's R-level progress list, so nothing terminates it on
  your way out (including the error path — raise errors after `done()`, or use
  `R_ExecWithCleanup()`/cleancall, which the header supports).
- Poll `CLI_SHOULD_TICK` and only then update; that is the documented way to
  keep the overhead negligible. It is a per-translation-unit `static` pointer
  into cli's timer: it works only in the file that created the bar, or after
  `cli_progress_init_timer()` in that file. Elsewhere it is always 0.
- Strings (`set_name()`, `set_status()`, `set_format()`) are `const char *` and
  become `Rf_mkString()` — native encoding. Pass ASCII or
  `Rf_translateChar()`. Keep user text out of `set_format()`, which is
  glue-evaluated.
- Bars shorter than `cli.progress_show_after` (2 s) never appear, so don't add
  one to a 100 ms loop. Full detail and the remaining gotchas:
  `package-integration.md`.

## Random numbers

```c
#include <R_ext/Random.h>

GetRNGstate();
for (R_xlen_t i = 0; i < n; ++i) {
  out[i] = unif_rand();
}
PutRNGstate();
```

- `GetRNGstate()` before generating anything, `PutRNGstate()` after — required
  for `unif_rand()`, `norm_rand()`, `exp_rand()`, `R_unif_index()` and for
  Rmath's `r*` functions (`rnorm`, `rnbinom`, ...). These names are never
  remapped.
- `GetRNGstate()` can allocate (it lazily creates `.Random.seed`), so protect
  anything you hold across it.
- There is no C API to choose the generator or set the seed: evaluate
  `RNGkind()`/`set.seed()` as R calls instead. `R_unif_index(n)` uses the
  algorithm selected by the `sample.kind` option, so it matches R-level
  `sample.int()` — do not reimplement sampling.
- Never use `rand()`, `random()`, `drand48()`, `<random>`, or any system RNG:
  `R CMD check` flags the symbols and results are not reproducible from R.
- Keep the Get/Put window as small as possible: if the code errors or is
  interrupted in between, the seed is not written back. If that matters, put
  `PutRNGstate()` in an `R_UnwindProtect()` cleanup.
- After `pwilcox`/`qwilcox`/`dwilcox` and the `signrank` equivalents, call
  `wilcox_free()`/`signrank_free()`.

## Printing

Use `Rprintf()`/`REprintf()` (`Rvprintf`/`REvprintf` for `va_list`), never
`printf`/`fprintf`/`std::cout`: R's output may be redirected by `sink()` and
needs to interleave correctly with R-level output. Finish complete lines with
`\n`. Use `Rf_warning()` for anything the user must notice; `REprintf()` for
diagnostics from C internals only. For `message()`-style notifications from C,
`R_ShowMessage()`; to dump a `SEXP` while debugging, `Rf_PrintValue()`. In C++,
the `Rvprintf` family needs C++11 or `R_USE_C99_IN_CXX`.

## Files and utilities

- `R_tmpnam()`/`R_tmpnam2()` return a `malloc`ed path: free it with
  `R_free_tmpnam()`, never `free()`. A `NULL` prefix or extension becomes `""`.
- `R_ExpandFileName()` turns `~/` into the home directory — C libraries that
  open the path themselves will not do it.
- `R_compute_identical(a, b, flags)` mirrors `identical()` (*experimental*); the
  third argument is a bitmask for non-default options, and R's `identical()`
  defaults correspond to `16` (`!IGNORE_ENV`).

## Rmath and numerical code

`<Rmath.h>` exposes the routines behind R's math: `d/p/q/r` distribution
functions and the special functions. With `R_NO_REMAP_RMATH` defined, names take
an `Rf_` prefix (`Rf_dnorm4()`, `Rf_pnorm5()`, `Rf_qnorm5()`).

- Distribution functions take trailing `lower_tail` and `log_p` flags; the
  exponential and gamma distributions are parametrized by **`scale`, not
  `rate`** — passing a rate is a silent wrong-answer bug.
- `R_pow()`/`R_pow_di()` match R's `^` for 0/`NA`/`Inf`/`NaN`, unlike C's `pow()`.
- `fmax2()`/`fmin2()` return `NaN` if *either* argument is `NaN`, the opposite
  of C99's `fmax()`. Prefer `Rtanpi()` to the platform's `tanpi()`.
- Compose probabilities in log space with `log1pexp()`, `log1pmx()`,
  `logspace_add()`/`logspace_sub()` rather than `log(exp(x))`.
- Under C++ `Rmath.h` does not include `<math.h>`: declare `log1p()`/`expm1()`/
  `cospi()` yourself or define `__STDC_WANT_IEC_60559_FUNCS_EXT__` before
  including it, or you may silently get the platform's less accurate versions.
- An `r*` function (`rnorm`, `rnbinom`, …) uses R's RNG: bracket it with
  `GetRNGstate()`/`PutRNGstate()`. `wilcox_free()`/`signrank_free()` free the
  cache after `pwilcox`/`qwilcox`/`dwilcox` and the `signrank` family; they are
  declared in `Rmath.h` only from R 4.2.0.

Optimization, integration, and linear algebra (`WRE §6.8`, `§6.9`, `§6.11`):
`optim`-style minimizers and `Rdqags()`/`Rdqagi()` integration take a C callback
with an opaque `void *ex` for your data (a `SEXP` there is not protected for you);
there is no finite-difference or Hessian helper. For matrices call the
BLAS/LAPACK routines in `<R_ext/BLAS.h>`/`<R_ext/LAPACK.h>` — Fortran calling
conventions, so every argument is a pointer and character arguments need a length
(`FCONE`); the LINPACK-era routines are legacy. Prefer doing this from R unless
profiling says otherwise.

## Non-API entry points: the usual replacements

R CMD check reports these; fix them rather than suppressing the note.

| Non-API | Use instead |
|---|---|
| `EXTPTR_PTR/TAG/PROT` | `R_ExternalPtrAddr/Tag/Protected` |
| `OBJECT`, `IS_S4_OBJECT` | `Rf_isObject`, `Rf_isS4` |
| `ATTRIB` | `Rf_getAttrib`, `ANY_ATTRIB` |
| `SET_ATTRIB`, `SET_OBJECT` | `Rf_setAttrib`, `DUPLICATE_ATTRIB`, `CLEAR_ATTRIB` |
| `STRING_PTR`, `DATAPTR`, `STDVEC_DATAPTR` | `STRING_PTR_RO`, `DATAPTR_RO` |
| `REAL0`, `COMPLEX0` | `REAL`, `COMPLEX` |
| `IS_ASCII`, `IS_UTF8`, `IS_LATIN1`, `IS_BYTES` | `Rf_charIsASCII`, `Rf_charIsUTF8`, `Rf_charIsLatin1` |
| `GetOption` | `Rf_GetOption1` |
| `ENCLOS`, `BODY`, `FORMALS`, `CLOENV` | `R_ParentEnv`, `R_ClosureBody`, `R_ClosureFormals`, `R_ClosureEnv` |
| `Rf_findVar`(InFrame) | `R_getVar`, `R_getVarEx`, `R_existsVarInFrame` |
| `Rf_allocSExp`, `SET_TYPEOF` | `R_NewEnv`, `R_mkClosure`, `Rf_allocLang` |
| `SETLENGTH` | `Rf_lengthgets`, `Rf_xlengthgets` |
| `VECTOR_PTR` | `VECTOR_ELT` (removed in R 4.6.0; it compiled and threw at runtime in 4.5.x) |
| `R_lsInternal` | `R_lsInternal3` (experimental) |
| `PRVALUE`, `PRCODE`, `SET_PRENV` | `R_GetBindingType`, `R_DelayedBindingExpression`, `R_ForcedBindingExpression` (R ≥ 4.6.0, experimental) |
| `ENVFLAGS`, `SET_ENVFLAGS` | `R_EnvironmentIsLocked`, `R_LockEnvironment` |
| `SET_FORMALS`, `SET_BODY`, `SET_CLOENV` | `R_mkClosure` |
| `SET_PRINTNAME`, `SYMVALUE` | create the symbol with `Rf_install()`; never mutate one |
| `R_NamespaceRegistry` | `R_getRegisteredNamespace` (R ≥ 4.6.0) |
| `Rf_GetOption` | `Rf_GetOption1` — removed from the headers in R 4.6.0, so it no longer compiles |
| `R_GetCurrentEnv` | pass `environment()` down from R |
| `isFrame` | `Rf_isDataFrame` |
| `R_data_class` | `R_class` |
| `NAMED`, `SET_NAMED` | `MAYBE_SHARED`, `MAYBE_REFERENCED`, `MARK_NOT_MUTABLE` |

`Rf_length()`/`LENGTH()` are still API and are fine for anything that cannot be
long; they are only wrong for long vectors — see the rules under "Vectors and
lengths" above.

## Where this comes from

R-exts §5.9.1 (GC), §5.9.2 (allocation), §5.9.3 (types), §5.9.4 (attributes),
§5.9.7 (lists), §5.9.8 (character data), §5.9.10–§5.9.11 (variables, convenience
functions), §5.9.13 (copying), §5.9.14 (resizing), §5.10 (.Call/.External),
§5.11 (evaluating R expressions), §5.13 (external pointers), §5.14 (accessors),
§5.15 (character encoding), §5.16 (compact representations), §6.1 (memory),
§6.2 (error signalling), §6.3 (RNG), §6.4 (NA and special values), §6.5
(printing), §6.6 (mathematical functions), §6.7 (numerical utilities), §6.8
(optimization), §6.9 (integration), §6.10 (utility functions), §6.11 (linear
algebra), §6.13 (condition handling and cleanup), §6.14 (interrupts), §6.15
(C stack checking), §6.23 (moving into C API compliance).

The per-entry-point gotchas ("crashes on `NULL`", "can allocate", "the result
must be protected") are drawn from
[r-internals](https://hadley.github.io/r-internals/), a Quarto book documenting
R's C API entry point by entry point with status, protection and error behaviour.
