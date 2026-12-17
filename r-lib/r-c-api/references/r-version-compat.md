# Supporting older R versions

What to do when the package's floor (its `DESCRIPTION` `Depends: R (>= x.y.z)`)
is older than the R you are developing against — for example R 4.1.

The rules in the rest of this skill are written against R 4.5/4.6. Most of them
still hold for a 4.1 floor, but the API surface, the C standard, and the
non-API story do not.

## 1. Find the floor, then write the intersection of the C standards

Read the floor from `DESCRIPTION` first. Then:

- **C standard.** On Windows, R before 4.3.0 targets C99; R 4.5.0 and later
  compile as C23. Code that must build on both is written as **C99 that is also
  valid C23**, which mostly means:

  - no C11-only features (`_Static_assert`, anonymous unions/structs,
    `<stdatomic.h>`, `_Generic` in headers shared with C++)
  - never use `bool`, `true`, `false`, `nullptr` as identifiers
  - always `f(void)`, never `f()` (C23 changes `()` to mean "no arguments")
  - get `bool` from `<stdbool.h>` (present since C99)
  - don't rely on `int` function declarations being implicit (C99 already made
    that an error); `-Wstrict-prototypes` clean
- **Don't declare a C standard you can't have.** `SystemRequirements: USE_C17`
  needs `Depends: R (>= 4.3.0)`. With a 4.1 floor, write C99-compatible code and
  declare nothing; C17/C23 compilers compile C99 code without complaint.
- **C++**: `CXX_STD` must not ask for more than the floor's toolchain provides.
  C++17 is the default from R 4.3.0; on an older floor stay with C++14 unless
  you also bump `Depends`.
- **`Makevars.ucrt`** is only read by R ≥ 4.2.0; older R reads `Makevars.win`.
  If you ship a Windows Makevars at all, keep both in sync.

## 2. Guard the new API, and shim it — never the other way round

```c
#include <Rversion.h>          /* R.h does NOT include it */

#if R_VERSION < R_Version(4, 5, 0)
# define ANY_ATTRIB(x) (ATTRIB(x) != R_NilValue)
# define CLEAR_ATTRIB(x) SET_ATTRIB(x, R_NilValue)
# define Rf_isDataFrame(x) Rf_inherits((x), "data.frame")
#endif
```

Rules:

- `R_VERSION >= R_Version(4, 5, 0)` — use the `R_Version()` macro, never a
  hard-coded number like `40500`.
- **Define the new name for old R, never the old name for new R.** A shim in the
  `#if R_VERSION < ...` branch may call the old non-API spelling (`ATTRIB`,
  `IS_UTF8`); that branch is not compiled on new R, where those calls would be
  reported or missing. The reverse (aliasing `ATTRIB` to `ANY_ATTRIB` for new
  R) breaks the moment the old spelling is removed.
- The idiom is what dplyr's `src/dplyr.h` does; WRE §6.23.9 "Some backports"
  documents the same approach, and the appendix of
  [r-internals](https://hadley.github.io/r-internals/compliance.html) collects a
  tested backport block (`R_class`, `R_resizeVector`, `R_duplicateAsResizable`,
  `DATAPTR_RW`, …). Copy from those before writing your own shim.
- `#include <Rversion.h>` wherever `R_VERSION` is used. `R.h` does not include
  it, and a guard whose macro is undefined silently compiles the wrong branch.

## 3. Version floors for the API this skill recommends

First version whose installed headers declare each entry point (checked against
the headers of R 2.15.3, 3.0.0, 3.4.0, 3.5.0 and 4.0.0–4.6.0). "≤ 3.4" means it
was already there at the earliest release sampled and needs no guard on any
plausible floor. Patch releases matter: `Rf_allocLang` appears in **4.4.1**, not
4.4.0.

| Available | Entry points |
|---|---|
| ≤ 3.4 | `PROTECT_WITH_INDEX`, `REPROTECT`, `R_ToplevelExec`, `Rf_GetOption1`, `R_ExecWithCleanup`, `R_forceAndCall`, `Rf_shallow_duplicate`, `R_tryCatch`, `R_tryCatchError`, `R_lsInternal3`, `MAYBE_SHARED`, `MAYBE_REFERENCED`, `MARK_NOT_MUTABLE` |
| 3.0.0 | `R_xlen_t`, `XLENGTH`, `R_CheckStack2` |
| 3.5.0 | `REAL_RO`, `INTEGER_RO`, `LOGICAL_RO`, `DATAPTR_RO`, `STRING_PTR_RO`, `DATAPTR_OR_NULL`, `INTEGER_GET_REGION`, `REAL_GET_REGION`, `R_UnwindProtect`, `R_MakeUnwindCont` |
| 4.0.0 | `R_withCallingErrorHandler` |
| 4.2.0 | `R_existsVarInFrame` |
| 4.4.1 | `Rf_allocLang` |
| 4.5.0 | `ANY_ATTRIB`, `CLEAR_ATTRIB`, `VECTOR_PTR_RO`, `Rf_charIsASCII`, `Rf_charIsUTF8`, `Rf_charIsLatin1`, `Rf_isDataFrame`, `Rf_asBool`, `Rf_asRboolean`, `R_getVar`, `R_getVarEx`, `R_mkClosure`, `R_ClosureFormals`, `R_ClosureBody`, `R_ClosureEnv`, `R_ParentEnv` |
| 4.6.0 | `R_class`, `R_mapAttrib`, `R_getAttributes`, `R_hasAttrib`, `R_nrow`, `R_ncol`, `R_altrep_class_name`, `Rf_isScalarString`, `R_resizeVector`, `R_allocResizableVector`, `R_envSymbols`, `R_getRegisteredNamespace` |

Removed or hidden along the way (so unusable regardless of how old your floor
is, because the code still has to compile on current R): `VECTOR_PTR` (removed
in 4.6.0 — in 4.5.x it compiled and threw at runtime), `SETLENGTH`,
`TRUELENGTH`, `EXTPTR_PTR`, `Rf_isFrame`, the `*0` accessors (`LOGICAL0`,
`REAL0`, …) and `DATAPTR` as a documented entry point (it is still declared in
the 4.6.1 headers for Bioconductor packages, but `R CMD check` reports it).
`Rf_GetOption`, `R_lsInternal` and `R_nchar` were removed from the headers
outright in 4.6.0 (no shim, no warning: the code no longer compiles).
`Calloc`/`Realloc`/`Free` were removed in 4.5.0; `R_Calloc`/`R_Realloc`/
`R_Free` (in `R_ext/RS.h`) are present in 4.1.0 (checked) and later, so use
them unguarded on any floor from 4.1.

Several rows above are *experimental* in R's own classification rather than
plain API — `R_forceAndCall` and `R_lsInternal3` (≤ 3.4), `R_nrow`, `R_ncol`,
`R_mapAttrib`, `R_envSymbols` (4.6.0). They are usable, but they may change
without a deprecation cycle, so keep them behind your own wrapper.

In `Rmath.h`, `wilcox_free()` and `signrank_free()` are declared only from
R 4.2.0: on an earlier floor declare them yourself
(`extern void wilcox_free(void);`) if you call the Wilcoxon or signrank
distributions.

One caveat on the oldest rows: `NAMED`, `MAYBE_SHARED` and `MARK_NOT_MUTABLE`
existed as declarations long before they meant what they mean now. Reference
counting arrived in **R 4.0.0**; before that the macros were the old NAMED
mechanism. On a floor below 4.0, treat the copy-on-modify rules in
`memory-and-gc.md` as 4.0+ behaviour and duplicate defensively.

## 4. Prefer the version-independent idiom over a shim

For most version differences there is a spelling that works everywhere, and it
is better than a shim because it is one code path:

| Instead of | Write | Why |
|---|---|---|
| `Rf_charIsUTF8(x)` + `CHAR(x)` | `Rf_translateCharUTF8(x)` | it already checks the encoding flags and is correct on every version (WRE §6.23.6 makes the same point) |
| `Rf_isDataFrame(x)` | `Rf_inherits(x, "data.frame")` | same result, any version |
| `ANY_ATTRIB(x)` | `Rf_getAttrib(x, R_NamesSymbol)`-style probes, or `ATTRIB(x) != R_NilValue` behind a shim | attribute probing is rarely on a hot path |
| `Rf_asBool(x)` | `Rf_asLogical(x)` + an explicit `NA_LOGICAL` check | the check gives a better message anyway |
| `Rf_allocLang(n)` | `Rf_lang2()`…`Rf_lang6()`, or `LCONS(R_NilValue, Rf_allocList(n - 1))` | `Rf_allocLang` is 4.4.1+ |
| `R_class(x)` | `Rf_inherits()`, or `Rf_getAttrib(x, R_ClassSymbol)` when you want only the explicit attribute | implicit class needs `R_class`, which is 4.6+ |
| `R_getVar(sym, env, TRUE)` | `Rf_findVar(sym, env)` behind a shim | `Rf_findVar` is non-API on 4.6 but compiles in the old branch |

`R_xlen_t`/`XLENGTH` are free on any floor from 3.0, so the long-vector rules
apply unchanged. `R_UnwindProtect` is free on any floor from 3.5, so the cleanup
rules apply unchanged.

## 5. Non-API calls on old R

On R 4.1, most of the functions that 4.6 reports as non-API are ordinary,
undocumented-but-present entry points, and the *replacement* does not exist yet.
So for an old floor you must be willing to call the old spelling — inside an
`#if R_VERSION < ...` branch:

```c
#if R_VERSION < R_Version(4, 5, 0)
# define ANY_ATTRIB(x) (ATTRIB(x) != R_NilValue)   /* ATTRIB was fine on 4.4 */
#endif
```

But do not let the old branch grow: only shim what you actually need, keep the
`#else` path on documented API, and expect to delete the shim when the floor
moves. A package whose floor is 4.1 and which also calls `DATAPTR`, `NAMED`, or
`SETLENGTH` will simply stop compiling on R 4.6 — those are not shimmable.

## 6. What vendoring the rlang C library buys you here

If the package uses the rlang/vctrs dialect (`style.md`), the vendored
`src/rlang/` already carries these polyfills (`rlang-types.h` defines
`ANY_ATTRIB`, `CLEAR_ATTRIB`, `R_mapAttrib`, `VECTOR_PTR_RO` under
`#if R_VERSION < ...`), and rlang itself supports `Depends: R (>= 4.0.0)`. That
is a genuine reason to vendor it for a C-heavy package with an old floor — you
inherit the version handling along with the rest of the library. For a package
with two entry points, write the two shims yourself.

## 7. Prove it on the old R

- **CI matrix**: add the floor to the `r-version` list of `setup-r` in the
  r-lib/actions `R-CMD-check` workflow (`r-version: ['4.1', 'release']`), or add
  a job that runs `oldrel-4` (the oldest `oldrel` r-lib/actions supports may be
  newer than your floor — check).
- **Locally**: install the old R (or run a container for it), then
  `R CMD INSTALL .` and `R CMD check`. A compile error from a missing declaration
  is the failure mode you are looking for.
- **Check what you call**: `tools:::funAPI()` (current R only — it has no
  version column, so use the table above to date an entry point), and
  `grep -rn "R_VERSION" src/` to see which shims the package already has.
- `R CMD check` on current R still has to pass: the shims must not leave the
  new-R branch calling a removed name.
