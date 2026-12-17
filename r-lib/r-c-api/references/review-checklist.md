# Review checklist for C code in R packages

Use this when reviewing a diff that touches `src/`, or when a package has crashed, hung, or started returning wrong answers. Work top to bottom; the categories are ordered by how often they are the actual bug.

Sources: Tomáš Kalibera's "Common PROTECT errors" (R blog, 2019-04-18) and rchk PROTECT guide, Writing R Extensions §5.9.1/§5.16/§6.23, [r-internals](https://hadley.github.io/r-internals/) for the per-entry-point traps in section I, [r-lib/rray](https://github.com/r-lib/rray) for the reading passes below, and the r-lib sources.

## Before calling a C change done: two reading passes

Run these as separate, explicit passes over the diff — the same way formatting is a separate step, not folded into "look the code over once". They are the check that finds protection bugs and long-vector bugs, so do them before you report the change finished.

1.  **The protection pass.** For every new or touched `SEXP`/`r_obj*`, name the function it is next passed to or read by, and check whether that function allocates before it protects or consumes the value. A value is not safe just because it looks used immediately — the callee's own allocations count.
2.  **The long-vector pass.** For every new or touched size, location, stride or count, check that it is `R_xlen_t`/`r_ssize` and not `int`. Look hardest at `(int)` casts, `int` loop counters, and products of dimensions: a single dimension fits in an `int`, its product may not.

## A. Garbage collection and protection

1.  **A fresh object left unprotected across any call that might allocate.**
    ```c
    SEXP a = Rf_coerceVector(x, INTSXP);   /* BUG: b's allocation can collect a */
    SEXP b = Rf_coerceVector(y, INTSXP);
    ```

    Assume every function allocates — including `Rf_install()`, `PutRNGstate()`, `Rf_getAttrib()`, and `REAL()` on an ALTREP input. rchk also reports `Rf_install()` on a variable string as risky for the same reason.
2.  **Two or more unprotected allocating arguments in one call.** Argument evaluation order is unspecified, so `Rf_lang3(f, Rf_lang2(g, x), Rf_ScalarReal(1))` can lose the inner call. Protect each intermediate, or build the call step by step.
3.  **Passing an unprotected fresh object into a function** that may collect before it reads it, e.g. `Rf_eval(Rf_lang2(fn, x), env)`.
4.  **`UNPROTECT` before the last use of an object**, or on one branch only.
5.  **Protection imbalance** on early return or error branches. `Rf_error()` does not need a balancing `UNPROTECT`, but every normal path does.
6.  **`PROTECT` inside an unbounded loop** without matching release — eventually "protect(): protection stack overflow". Use `PROTECT_WITH_INDEX()` + `REPROTECT()`.
7.  **`static SEXP` caches** that are not symbols, and not preserved with `R_PreserveObject()` (plus a release at unload) or `MARK_NOT_MUTABLE()`.

## B. Lengths, indices, arithmetic

8.  `LENGTH()` or `int n` on inputs that may be long vectors: `LENGTH()` errors outright on a long vector. Use `XLENGTH()`/`Rf_xlength()` and `R_xlen_t` everywhere, including loop counters.
9.  `int` overflow in `nrow * ncol`, offsets, or size computations feeding `Rf_allocVector()`/`R_alloc()`.
10. Integer accumulation that overflows to `INT_MIN`, which **is** `NA_INTEGER`. Accumulate in `double` or `int64_t` and range-check.
11. 1-based to 0-based index conversion without checking `i < 1 || i > n` and `i == NA_INTEGER` first.
12. `memcpy`/`memset` on the data pointer of a zero-length vector: the pointer may be `0x1`. Guard with `if (n > 0)`.

## C. NA and logical semantics

13. `LOGICAL(x)[i]` used as a C boolean: `NA_LOGICAL` (`INT_MIN`) is truthy.
14. Unchecked NA from `Rf_asLogical()`/`Rf_asInteger()`. `Rf_asInteger(3.9)` silently truncates, `Rf_asInteger("abc")` warns and returns NA. For a flag argument use `Rf_asBool()`/`Rf_asRboolean()` (R ≥ 4.5), which error on NA.
15. Assigning `NA` to an `Rboolean` (a two-value enum).
16. `x == NA_REAL` (never true). Use `ISNAN()` (NA or NaN) or `ISNA()` (NA only) deliberately; `R_FINITE()` for finite checks, never `isfinite()`.
17. Forgetting NA propagation for `NA_STRING` (compare by pointer against `NA_STRING`) and for `NA_INTEGER` in arithmetic.

## D. Types and predicates

18. `REAL(x)[i]` / `INTEGER(x)[i]` with no `TYPEOF()` check. The accessor errors with an internal-sounding message; validate at the boundary instead.
19. `Rf_is*` predicates with S semantics instead of `TYPEOF`: `Rf_isNumeric()` accepts logical and rejects factors; `Rf_isVector()` is true for lists and expressions; `Rf_isFrame()` no longer exists (use `Rf_isDataFrame()`, R ≥ 4.5). Prefer `switch (TYPEOF(x))` plus `Rf_inherits()`.
20. Classed vectors treated as their base type: a factor is an `INTSXP` with levels (use `Rf_asCharacterFactor()`), `Date` is a `REALSXP`, `POSIXlt` is a list.

## E. Strings and symbols

21. `SET_STRING_ELT(x, i, v)` with a `STRSXP` (`Rf_mkString()`) instead of a `CHARSXP` (`Rf_mkChar()`). Check the argument order of `SET_STRING_ELT(vector, index, value)` and `SET_VECTOR_ELT()`.
22. `Rf_mkChar()` on non-ASCII bytes with no encoding: use `Rf_mkCharCE(s, CE_UTF8)` / `Rf_mkCharLenCE()`.
23. Reading `CHAR()` and assuming UTF-8: use `Rf_translateCharUTF8()`.
24. Writing through `CHAR()` — `CHARSXP`s are interned and shared.
25. `Rf_install()` on user-supplied or per-row strings. Symbols are never collected, so this grows without bound. Install fixed names once.
26. `Rf_error(msg)` where `msg` contains user data (format-string bug): `Rf_error("%s", msg)`. `sprintf`/`vsprintf` are flagged by CRAN; use `snprintf()`.

## F. Copying and mutation

27. Mutating a `.Call` argument in place. `.Call` does not copy: check `MAYBE_REFERENCED()`/`MAYBE_SHARED()` and duplicate, or allocate your own result.
28. Mutating an element of a shallow-duplicated list (the elements are shared).
29. Returning `Rf_allocVector()` output with slots unfilled: atomic vectors come back as garbage, only `VECSXP`/`STRSXP` are zeroed.
30. Writable `STRING_PTR`/`VECTOR_PTR`/`DATAPTR` (non-API, removed or hidden by R 4.6). Use `*_PTR_RO()` and the `SET_*_ELT()` writers.

## G. ALTREP

31. `INTEGER()`/`REAL()`/`DATAPTR` on an ALTREP input forces materialisation (`1:10` expands; `1:(2^31)` would need ~16 GB). Use `*_ELT()` for sparse access and `*_GET_REGION()` for chunked scans.
32. Assuming `DATAPTR_OR_NULL()` is non-NULL — it returns `NULL` for unmaterialised ALTREP. Use it as a fast path, not a guarantee.
33. Writing through a pointer from an ALTREP object (`DATAPTR_RW` is for ALTREP *method implementations* only).
34. `*_ELT()` per element in a tight loop over a large ALTREP vector: each call dispatches. Read regions instead.

## H. Control flow, resources, environment

35. `malloc`/`R_Calloc`/`fopen`/locks held across anything that can longjmp (`Rf_error`, `R_CheckUserInterrupt`, allocation failure, `Rf_eval`, a warning turned into an error). Use `R_alloc()` (freed automatically), `R_UnwindProtect()`, `R_ExecWithCleanup()`, or an `on.exit()` in the R wrapper. In C++, a longjmp skips destructors.
36. `R_alloc()` memory escaping the call (stored in a static, an external pointer, or a struct that outlives `.Call`).
37. No `R_CheckUserInterrupt()` in a long loop, or one on every iteration.
38. R API calls from worker threads (OpenMP or pthreads), including `REAL()` on a possibly-ALTREP input, allocation, and `Rf_error()`.
39. CRAN-flagged libc use: `exit`, `abort`, `printf`/`puts`/`stdout`/`stderr`, `rand`/`srand`, `sprintf`/`vsprintf`. Missing `GetRNGstate()`/ `PutRNGstate()` around `unif_rand()`.
40. Non-API entry points that R CMD check now reports (some as WARNINGs since R 4.6): `ATTRIB`, `SET_ATTRIB`, `SET_TYPEOF`, `Rf_allocSExp`, `Rf_findVar*`, `ENCLOS`, `BODY`/`FORMALS`/`CLOENV`, `PRVALUE`/`PRCODE`, `R_lsInternal`, `Rf_GetOption`, `SETLENGTH`/`TRUELENGTH`, `OBJECT`, `IS_S4_OBJECT`, `LEVELS`, `NAMED`, `STRING_PTR`, `VECTOR_PTR`, `DATAPTR`. Replace per the table in `r-api-cookbook.md`, or check what `tools:::funAPI()` says about the entry point. Some of them are gone rather than noisy: `Rf_GetOption`, `R_lsInternal`, `R_nchar` and `VECTOR_PTR` were removed from the headers in R 4.6.0 (in 4.5.x `VECTOR_PTR` still compiled and threw at runtime). `DATAPTR` is still declared in the 4.6.1 headers for Bioconductor packages, but it is reported as non-API all the same.
41. `void f()` prototypes (`-Wstrict-prototypes` needs `f(void)`), and C23 keyword clashes: `bool`, `true`, `false`, `nullptr` used as identifiers. Packages compile as C23 from R 4.5.0.

## I. Per-entry-point traps

Each of these is documented entry by entry in [r-internals](https://hadley.github.io/r-internals/). They are the ones most often missed when the code looks right.

42. `Rf_getAttrib()` treated as never allocating: it returns a borrowed reference, except `row.names` on a data frame, which expands the compact `c(NA_integer_, -n)` form into a fresh vector. Protect that result.
43. A C string passed to `Rf_mkChar()`, `Rf_mkCharCE()`, `Rf_mkString()` or `Rf_ScalarString()` without a `NULL` check — all four crash R.
44. Appending to a pairlist the code does not own: `Rf_listAppend()` mutates its `source` in place. Duplicate first, or build the pairlist yourself.
45. `R_qsort()` on data containing `NA` (it does not handle them), an in-place sort assumed stable, or `R_orderVector()` output treated as 1-based — `R_qsort*()` ranges are 1-based and `R_orderVector()` indices are 0-based.
46. `Rf_coerceVector()` return value checked for failure (`NULL`, `R_NilValue`, a falsy `SEXP`): it signals an error instead, so there is nothing to check.
47. Environment and attribute access assumed to be side-effect free: `R_getVar()` triggers active bindings and forces promises, `R_nrow()`/`R_ncol()` may dispatch on `dim` — protect across them and hold no pointers.
48. `TYPEOF(x) == INTSXP` used to gate integer-only code: it is true for factors, while `Rf_isInteger()` is false for them, so the two are not interchangeable. Likewise `Rf_isNewList(R_NilValue)` is true and `Rf_isVectorAtomic(R_NilValue)` is false, unlike the R predicates.
49. `R_ParentEnv()` called on `R_EmptyEnv`: it returns `R_NilValue`, not an error, so a parent walk has to stop on `env == R_EmptyEnv` (or on `R_NilValue`) rather than on an error. Or a binding removed by any route other than `Rf_defineVar(sym, R_UnboundValue, env)`.
50. A closure's body inspected as a language object: any function not from `parse()` may be byte-compiled. Use `R_ClosureExpr()` and check `R_BytecodeExpr()` first.
51. `R_tmpnam()` freed with `free()` (use `R_free_tmpnam()`), and `R_CheckStack()` relied on as the only recursion guard — it is not available on every platform.

## Mechanical pass

`assets/lint/lint-c-api.sh` in this skill runs the machine-checkable items of this list over `src/` (or the paths you give it), from the package root:

```bash
<skill>/assets/lint/lint-c-api.sh src/
<skill>/assets/lint/lint-c-api.sh --json src/   # machine-readable, one finding per rule id
```

The script is a convenience: the same scan is `ast-grep scan --config <skill>/assets/lint/sgconfig.yml src`.

It needs [ast-grep](https://ast-grep.github.io) >= 0.25 (`brew install ast-grep`, `pip install ast-grep-cli`, `npm i -g @ast-grep/cli`): the C patterns need its tree-sitter parse, so comments and string literals never match. Each finding prints the checklist section it comes from (`= review-checklist.md B.8`). Read a finding as a place to look: `error` means the pattern is a bug (a `NA_REAL` comparison, a non-API entry point, a `STRSXP` in `SET_STRING_ELT()`, a CRAN-flagged libc call); `warning` means fix it or justify it with a `// ast-grep-ignore: <rule-id>` comment on the line. Vendored sources (`src/yyjson.c`, `src/rlang/`) are not yours to change: pass the paths you own, or list them under `ignores` in `sgconfig.yml` (`"**/yyjson.c"`).

The rules, one YAML file per rule (the file name is the rule id):

| Rule | Flags | Section |
|---|---|---|
| `assets/lint/rules/length-on-vector.yml` | `LENGTH()` and `Rf_length()` | B.8 |
| `assets/lint/rules/xlength-cast.yml` | `(int) XLENGTH(...)` | B.8 |
| `assets/lint/rules/protect-in-loop.yml` | `PROTECT()` inside a `for`/`while`/`do` loop | A.6 |
| `assets/lint/rules/static-sexp.yml` | `static SEXP` and `static r_obj*` declarations | A.7 |
| `assets/lint/rules/nested-alloc-in-args.yml` | one `Rf_lang*()` call nested in another's arguments | A.2 |
| `assets/lint/rules/na-comparison.yml` | `== NA_REAL`, `!= NA_REAL` (an int compared to `NA_INTEGER` is fine) | C.16 |
| `assets/lint/rules/rboolean-na.yml` | `Rboolean x = NA_LOGICAL` | C.15 |
| `assets/lint/rules/r-predicates.yml` | `Rf_isNumeric()`, `Rf_isVector()`, `Rf_isFrame()` | D.19 |
| `assets/lint/rules/set-string-elt-value.yml` | `SET_STRING_ELT()` given `Rf_mkString()` | E.21 |
| `assets/lint/rules/install-nonliteral.yml` | `Rf_install()` on a non-literal string | E.25 |
| `assets/lint/rules/error-format-string.yml` | `Rf_error()`/`Rf_warning()` with a non-literal format string | E.26 |
| `assets/lint/rules/libc-banned.yml` | `printf`, `sprintf`, `puts`, `rand`, `abort`, `exit`, `system` | H.39 |
| `assets/lint/rules/non-api-entry-point.yml` | `ATTRIB`, `DATAPTR`, `VECTOR_PTR`, `SETLENGTH`, `Rf_findVar*`, … | H.40 |
| `assets/lint/rules/r-tmpnam.yml` | `R_tmpnam()` without `R_free_tmpnam()` | I.51 |
| `assets/lint/rules/bare-remap-name.yml` | a call through the bare remapped name (`allocVector()`, `length()`) instead of the `Rf_` spelling; the names are the `R_NO_REMAP` block of `Rinternals.h` | SKILL.md rule 1 |

**Copying it into a package.** When the pass should be part of the package's own `make` targets and CI — not something that needs the skill installed to run — copy the whole directory rather than the individual files: the script reads `sgconfig.yml` from its own directory, so the copy is self-contained at any path.

```bash
cp -r <skill>/assets/lint tools/lint-c-api   # mkdir -p tools first if there is no tools/
```

```make
check-c:
	Rscript scripts/check-c.R
	tools/lint-c-api/lint-c-api.sh src
```

CI needs ast-grep itself (`pip install ast-grep-cli`, or `ast-grep/action`); that is the only dependency the pass adds. The copy belongs to the package: list its vendored paths under `ignores` in `tools/lint-c-api/sgconfig.yml`, add rules of its own there, and re-copy from a newer skill to pick up upstream rule changes. A package that would rather invoke ast-grep directly can drop the script — `ast-grep scan --config tools/lint-c-api/sgconfig.yml src` is the same scan, and exits 1 only on the `error`-severity rules.

Those rules cannot see the protection bugs, the `TYPEOF` guard you forgot, or a `static SEXP` that is deliberately a symbol. The shell patterns below still cover what a linter cannot:

```bash
grep -rn "PROTECT\|UNPROTECT\|KEEP\|FREE" src/*.c        # count them per function
grep -rn "\bLENGTH(\|\bint n\b" src/                     # long-vector risks
grep -rn "printf\|sprintf\|puts(\|rand(\|srand(\|abort(\|exit(" src/
grep -rn "static SEXP\|static r_obj" src/                # uninitialised caches
grep -rn "\.Call(\"" R/                                  # string symbol lookup
ls src/init.c                                            # registration present?
nm -g src/*.so | grep " T "                              # unexpected exports
R CMD check --as-cran pkg_*.tar.gz
tools:::funAPI()                                         # is the entry point API?
```

Then run the memory-safety tools in `testing-and-debugging.md`: rchk and the R-hub sanitizer/valgrind platforms are what CRAN's extra checks use, and rchk is the tool that actually finds protection bugs. `ci-and-checks.md` has the setup.

## Writing the review

- Report the pattern, the file and line, and the concrete fix. One issue per comment.
- Distinguish "this crashes" (protection, lengths, NA) from "this is non-portable" (types, flags) from "this is style".
- If a suspected bug depends on input the tests do not cover, say which input would trigger it and add the test.
