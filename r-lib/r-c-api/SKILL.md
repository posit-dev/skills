---
name: r-c-api
description: >
  Use when writing, reviewing, or debugging C code in an R package: `.Call`
  entry points and native routine registration; PROTECT and garbage-collection
  crashes; segfaults and stack imbalance; long vectors, ALTREP, encodings,
  interrupts and RNG; `src/Makevars`; a C API for other packages; progress bars
  from C; and validating `src/` with rchk, gctorture, valgrind or ASAN.
metadata:
  author: Garrick Aden-Buie (@gadenbuie)
  version: "1.0"
license: MIT
---

# C code in R packages, the r-lib way

**This file is an index, not the instructions.** The rules that keep C code from crashing R live in the reference files. Read the files the task needs *before* editing, in full — a summary of a protection rule is not the rule.

| If the task is to… | read first |
|---|---|
| write or change any C that allocates, stores, or returns objects | `references/memory-and-gc.md`, then `references/r-api-cookbook.md` |
| set up `src/`, `init.c`, `Makevars`, or a C API for other packages | `references/package-integration.md` |
| write C that must look like rlang/vctrs/cli code | `references/style.md` (plain C is the recommended default; the rlang/vctrs dialect is the alternative) |
| support an older R (a `Depends: R (>= x.y.z)` floor below 4.5) | `references/r-version-compat.md` |
| review `src/`, fix a crash, or explain a memory bug | `references/review-checklist.md`, then `references/memory-and-gc.md` |
| test, validate, or debug compiled code | `references/testing-and-debugging.md` |
| set up CI for the compiled-code checks (rchk, valgrind, sanitizers), or run them locally | `references/ci-and-checks.md` (the R-hub workflow first; containers locally as the fallback) |
| show progress from a long C loop, or raise styled errors from C | `references/package-integration.md` (cli's progress bar C API; cli has no C error API) |
| choose or interoperate with C++ (`cpp11`, `Rcpp`) or Rust | `references/cpp-alternatives.md` |

## Do you need C at all?

- R code slow? Vectorise it, or measure first (`bench::mark()`, `Rprof()`).
- A loop over atomic vectors, or a C library to bind: **plain C** — this skill, and what r-lib packages use for new code (rlang, vctrs, cli, purrr, `later`).
- An existing C++ library, templates, RAII: `cpp11` (r-lib) or `Rcpp`. Do not rewrite a working C++ layer to C, and do not write new C++ where C will do.
- Export an R wrapper, never a raw `.Call`.

## The rules that matter most

Each line is shorthand for a section in the references; when they conflict, the reference wins.

1.  `#define R_NO_REMAP` before the R headers and write `Rf_` everywhere; use only documented API entry points (check `tools:::funAPI()`).
2.  Register every entry point in `src/init.c` (`R_registerRoutines()`, `R_useDynamicSymbols(dll, FALSE)`), name it `ffi_<thing>()` (or the naming the package already uses), and call it as `.Call(ffi_thing, ...)` — never `.Call("thing", ...)`.
3.  Never modify an argument: `.Call` does not copy.
4.  Protect every object you keep, balance per function, and assume any call may allocate. `PROTECT` protects the object, not the variable.
5.  Store, don't protect: one protected container owns its elements. No `PROTECT` per loop iteration.
6.  No `SEXP` in C statics or globals unless it is a symbol or preserved at init.
7.  `R_xlen_t` and `XLENGTH()` for lengths and indices; guard zero-length data pointers; never write through a pointer into a `VECSXP`/`STRSXP`.
8.  Check `TYPEOF()` at the boundary and handle `NA` explicitly — `NA_LOGICAL` is truthy.
9.  `Rf_error()` (or rlang's `r_abort()`), never `abort`/`exit`/`printf`/`rand`. `Rf_error` longjmps: non-R resources need `R_alloc()` or `R_UnwindProtect()`.
10. `R_CheckUserInterrupt()` in long loops, `R_CheckStack()` in recursion.
11. Never write to a `CHARSXP`; `Rf_translateCharUTF8()` to read, `Rf_mkCharCE(s, CE_UTF8)` when the input is UTF-8.
12. Portable C only: `PKG_*` in `Makevars` and no flags, no `long` assumptions, no GNU make extensions, LF endings, and `f(void)` prototypes. Guard every entry point newer than the package's R floor with `R_VERSION >= R_Version(...)`.

## Workflow

1.  Set up: read the R floor from `DESCRIPTION` (`Depends: R (>= x.y.z)`); if it is below 4.5, read `references/r-version-compat.md` first and guard new API. Then `usethis::use_c("scale")` creates `src/` and adds `@useDynLib pkg, .registration = TRUE` to `R/pkg-package.R`. Write `src/init.c` — `use_c()` does not, and `R CMD check --as-cran` notes a package whose compiled code never calls `R_registerRoutines()`.

2.  Write the C: entry point `ffi_<thing>()` returning `SEXP`, workers `static`, prototypes in `src/pkg.h`. Follow `references/package-integration.md` and `references/memory-and-gc.md`; match the package's existing C dialect (`references/style.md`).

3.  Register it: add `CALLDEF(ffi_scale, 3)` to the table in `src/init.c`.

4.  Wrap it in R: validate types and lengths, `.Call(ffi_scale, x, ...)`, document with roxygen, add a NEWS bullet.

5.  Test it: the edge-case matrix in `references/testing-and-debugging.md` — zero length, `NA`/`NaN`/`Inf`, wrong types, shared inputs, ALTREP inputs, non-ASCII strings.

6.  Prove it before reporting done:

    ```bash
    Rscript -e 'devtools::document(); devtools::test()'
    R CMD build . && R CMD check --as-cran pkg_*.tar.gz
    ```

    Then run the mechanical pass over `src/` — `<skill>/scripts/lint-c-api.sh src/` flags `LENGTH()`, `PROTECT()` in a loop, static `SEXP` caches, `NA_REAL` comparisons, non-API entry points and the rest of the lintable patterns, each pointing at its checklist section; ast-grep when installed, a grep fallback when not — and do the two reading passes from `references/review-checklist.md`: the protection pass (for each touched `SEXP`/`r_obj*`, name its next consumer and whether it allocates first) and the long-vector pass (each touched size, stride and count is `R_xlen_t`, not `int`). If the package has a `.clang-format`, run `clang-format -i src/*.c src/*.h` over all src files (`assets/clang-format`).

    Then run rchk and the sanitizers (`references/testing-and-debugging.md` for the tools, `references/ci-and-checks.md` for where to run them: R-hub, the containers, or locally); `R CMD check --use-valgrind` and `gctorture2()` on one small case are the local fallbacks (`gctorture` is not a substitute for the reading passes or rchk).

A complete, annotated example (C source, `init.c`, `NAMESPACE`, R wrapper) is at the end of `references/package-integration.md`. Read it before writing your first entry point.

## Reviewing C code

Work through `references/review-checklist.md`. The categories, in the order bugs are usually found: missed `PROTECT` (rchk territory), `int`/`LENGTH()` on long vectors, `NA_LOGICAL` treated as false, type predicates used instead of `TYPEOF()`, `SET_STRING_ELT` with a `STRSXP`, `Rf_install()` on user strings, mutating a `.Call` argument, uninitialised `Rf_allocVector()` output, ALTREP materialisation, resources held across a longjmp, R API calls from worker threads, and non-API entry points.

Report each finding as file, line, the pattern, and the fix.

## Reference files

| File | Contents |
|---|---|
| `references/r-api-cookbook.md` | entry points, types, vectors and lengths, strings and encoding, lists and attributes, calling R from C, errors, interrupts, RNG, printing, Rmath and numerical code, non-API replacement table |
| `references/memory-and-gc.md` | the GC model, protection rules and idioms, error exits, `R_alloc` vs `R_Calloc`, state that outlives a call, external pointers and finalizers, "never modify inputs", ALTREP data pointers |
| `references/package-integration.md` | `src/` layout, registration and `init.c`, entry point naming, `Makevars` rules, C standards, the tightening C API, portability rules, threads and OpenMP, C APIs for other packages (including cli's progress bar C API), complete worked example, submission checklist |
| `references/style.md` | the recommended plain-C conventions first (layout, naming, protection counting, errors, globals, formatting), then the rlang/vctrs dialect: `r_obj*`, `KEEP`/`FREE`, `r_abort`, shelter objects, clang-format; plus what neither dialect does |
| `assets/clang-format` | the clang-format config for the dialect (from r-lib/rray, laid out to match `air format .`); copy to `src/.clang-format` |
| `scripts/lint-c-api.sh` | the mechanical pass: ast-grep rules over `src/` when ast-grep is installed, a grep fallback otherwise; each finding names its checklist section |
| `assets/lint/` | the ast-grep rules (`rules/*.yml`) and `sgconfig.yml` behind `scripts/lint-c-api.sh`; the directory is a self-contained ast-grep project, so a package can copy it in to own the rules |
| `references/r-version-compat.md` | C99∩C23 rules, `R_VERSION` guards and backport shims, a table of which entry points exist from which R version, version-independent spellings, testing on the old R |
| `references/testing-and-debugging.md` | test patterns and the edge-case matrix, rchk, gctorture, valgrind, ASAN/UBSAN, allocation profiling, lldb/gdb |
| `references/ci-and-checks.md` | the CI layers, setting up the R-hub workflow (`rhub_setup()`/`rhub_check()`), the platform table (rchk, valgrind, clang-asan, clang-ubsan, gcc-asan, m1-san, c23, lto, nold), running the r-hub containers locally with `r-check`, local flags and env knobs |
| `references/review-checklist.md` | 51 bug patterns to check, with fixes, and a mechanical grep pass |
| `references/cpp-alternatives.md` | when to use `cpp11`, `Rcpp`, or `extendr`, and how C and C++ interoperate |

## Sources

Writing R Extensions (Creating R packages §1, System and foreign language interfaces §5, The R API §6, Debugging §4); R NEWS for 4.5.0 and 4.6.0 and the installed headers of R 2.15.3–4.6.1 (for the version floors); Kalibera's "Common PROTECT errors" and rchk documentation; the R-hub and r-lib/actions documentation; the `src/` of r-lib/rlang, r-lib/vctrs and r-lib/cli; the `AGENTS.md` and sources of [r-lib/rray](https://github.com/r-lib/rray) (for the file layout, the reading passes, the formatter config and the long-vector test recipe); and [r-internals](https://hadley.github.io/r-internals/) — the per-entry-point status of each API function, and the traps recorded with it.
