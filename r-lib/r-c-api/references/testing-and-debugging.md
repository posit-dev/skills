# Testing and debugging C code in R packages

How to prove a `.Call` entry point is safe: what to test, which tool catches
which class of bug, and the exact commands.

Source: Writing R Extensions "Debugging" (§4.3 checking memory access, §4.4
debugging compiled code, §4.5 link-time optimisation), "Creating R packages"
(§1.3.1), Kalibera's rchk documentation, the r-hub documentation, and the test
suites of rlang and vctrs. Facts marked **(verified)** were checked on R 4.6.1.
The long-vector test recipe and the review passes are from `AGENTS.md` of
[r-lib/rray](https://github.com/r-lib/rray).

## Symptom → tool

| Symptom | Most likely cause | Tool that finds it |
|---|---|---|
| Crash or wrong answer after an allocation | SEXP unprotected across an allocation | **rchk** (static), the reading pass in `review-checklist.md`, `gctorture2()` on one small case |
| `stack imbalance in '.Call'` warning | PROTECT/UNPROTECT not balanced | read the code, then `gctorture2()` on one small case |
| Crash only on some inputs or large vectors | `int` overflow, zero-length pointer, ALTREP | edge-case tests, UBSAN |
| Nondeterministic wrong results | freed memory, or mutating a shared input | valgrind, ASAN |
| Wrong values, no crash | uninitialised `Rf_allocVector` memory or `R_alloc` memory | valgrind `--track-origins=yes` |
| R dies with no R error | `abort`/`exit`, C stack overflow, `printf` | R CMD check compiled-code check, `R_CheckStack()` |
| Works on Linux, fails on Windows | `long` is 32-bit, `int` vs `size_t`, encoding | CI matrix, UBSAN |
| Clean locally, fails CRAN's extra checks | UB, `PROTECT` bug, LTO type mismatch, `long double` | `rchk`, the sanitizers, `lto`/`nold` containers — see `ci-and-checks.md` |
| Hangs, can't Ctrl-C | missing `R_CheckUserInterrupt()` | review every unbounded loop |
| Slow, memory grows every call | `R_Calloc` without `R_Free`, `R_PreserveObject` without release, `Rf_install` on user strings | `Rprofmem()`, LSan |

## 1. Test from R, through the public wrapper

Tests are ordinary testthat tests in `tests/testthat/test-*.R`. Call the R
function that wraps `.Call`, and use unexported native symbols directly only for
internal coverage (they are in the package namespace, so a test can write
`.Call(ffi_test_foo, x)` — that is what rlang's `test-c-api.R` does).

```r
test_that("scale_c() handles edge cases", {
  expect_identical(scale_c(double()), double())
  expect_identical(scale_c(c(1, 2, 3)), c(-1, 0, 1))
  expect_identical(scale_c(c(1, NA, 3)), (c(1, NA, 3) - 2) / sqrt(2))
  expect_snapshot(error = TRUE, scale_c(1L))     # the R wrapper's error
  # the C error; reachable through the native symbol, not through scale_c()
  expect_snapshot(error = TRUE, .Call(ffi_scale, "a", NA_real_, NA_real_))
})
```

### The edge-case matrix every entry point gets

For each argument, and for the vector as a whole:

- **zero length** (`numeric(0)`), length 1, length 2, and a length that is not a
  multiple of anything internal
- **`NA`, `NaN`, `Inf`, `-Inf`** in every numeric argument; `NA_character_`
- **wrong types**: character, list, factor, data frame, `NULL`
- **attributes**: names, `dim` on a vector, a classed vector (`factor`, `Date`)
- **shared input**: pass the same vector twice (`f(x, x)`) and assert inputs are
  unchanged afterwards — this catches in-place mutation of a `.Call` argument
- **ALTREP inputs**: `1:5` instead of `c(1L, 2L, 3L, 4L, 5L)`; `as.character(1:5)`.
  `INTEGER(1:10)` materialises the compact sequence, so exercising both forms
  covers both code paths
- **long vectors**: `LENGTH()` **errors** on a long vector (verified), which is
  the cheapest way to notice you used it. `1:(2^31)` is a free compact sequence
  (stored as a double) that works for code reading element by element, but
  `REAL()` on it would need ~16 GB. Gate real long-vector tests behind
  `skip_on_cran()` and an opt-in env var. The cheap recipe (rray's): a
  `skip_if_not_testing_long_vectors()` helper reading an env var, a raw array
  with dimensions like `c(2^16, 2^15)` to keep memory low, an assertion on the
  **last** element — that is where an `int` overflow shows — and the suite run
  with `<PKG>_TESTING_LONG_VECTORS=true`. Every new exported function and new C
  code path gets one of these tests.
- **encodings**: UTF-8, latin1 and `"bytes"` strings through any argument that
  becomes a `CHARSXP`
- **numeric extremes**: `.Machine$integer.max`, sums that overflow to
  `INT_MIN` (which is `NA_INTEGER`), `-0`, denormals
- **errors and interrupts**: `expect_snapshot(error = TRUE, ...)` for message
  stability; then run the same tests under ASAN/LSan or valgrind to check that
  nothing leaks on the error path

```r
test_that("inputs are not modified", {
  x <- c(3, 1, 2)
  y <- x
  expect_identical(sort_c(x), c(1, 2, 3))
  expect_identical(x, y)
})

test_that("compact sequences work", {
  expect_identical(sort_c(1:5), sort_c(c(1L, 2L, 3L, 4L, 5L)))
})
```

### Optional: C-level unit tests (rlang's pattern)

rlang keeps a table of `{desc, bool (*fn)(void)}` in `src/internal/tests.c`,
exposes it through `ffi_c_tests()` as a data frame of descriptions and function
pointers, and `test-c-api.R` loops over it calling `test_that(desc, expect_true(run_c_test(ptr)))`.
That gives one testthat test per C test with no extra framework and no
test-only R code.

## 2. rchk: the PROTECT checker CRAN runs

rchk (Kalibera, https://github.com/kalibera/rchk) is static analysis for
protection bugs — the tool that actually finds missing `PROTECT` in a package
that never crashes locally. Its findings appear under "Additional issues" on
CRAN check pages. Read the reports next to Kalibera's "Common PROTECT errors"
(R blog, 2019-04-18) and his rchk PROTECT guide
(https://github.com/kalibera/cran-checks/blob/master/rchk/PROTECT.md); the
patterns it reports are listed in `review-checklist.md`.

Run it through R-hub rather than installing it:

```r
rhub::rhub_setup()                                    # once: writes .github/workflows/rhub.yaml
rhub::rhub_check(platforms = c("rchk", "valgrind", "clang-asan", "gcc-asan", "clang-ubsan"))
```

`gcc-asan` covers gcc-ASAN **and** gcc-UBSAN; `clang-asan`, `clang-ubsan`,
`valgrind`, `rchk` and `m1-san` mirror CRAN's extra checks. The same containers
run locally:

```bash
docker run --rm -v "$PWD/check:/check" ghcr.io/r-hub/containers/rchk:latest r-check
```

## 3. gctorture

`gctorture(TRUE)` forces a collection on (nearly) every allocation; it turns
some protection bugs into reproducible failures, at the cost of being extremely
slow.

```r
local_gctorture <- function(frame = parent.frame()) {
  gctorture(TRUE)
  withr::defer(gctorture(FALSE), envir = frame)
}
```

- `gctorture2(step, wait, inhibit_release = FALSE)` gives finer control;
  `R_GCTORTURE=<step>` starts torture at session start.
- `R CMD check --use-gct` runs examples, tests and vignettes under
  `gctorture(TRUE)`; set `_R_CHECK_GCT_N_=<n>` to use `gctorture2(n)`.
- Most effective with an R built `--enable-strict-barrier` (a build option for
  R, not for a package): every GC becomes full, freed nodes are marked, and
  accessors report the old type when handed one.
- **A clean gctorture run is not evidence of GC safety, and torture is not the
  way to look for protection bugs.** `gctorture(TRUE)` and `R_GCTORTURE=1` are
  far too slow to run over a suite: rray's rules say never to use them for this
  at all, and the check that actually finds these bugs is a reading pass over
  the diff (`review-checklist.md`) followed by rchk. If you do reach for
  torture, use a large step (`R_GCTORTURE=25 R_GCTORTURE_WAIT=100`) on one
  small, allocation-heavy case behind `skip_on_cran()`; a failure is a bug you
  found, and a clean run is not a bug you ruled out.

## 4. valgrind

```bash
R CMD check --use-valgrind pkg_*.tar.gz     # examples, tests, vignettes under valgrind
R -d "valgrind --tool=memcheck --leak-check=full --track-origins=yes" \
  --vanilla < pkg.Rcheck/pkg-Ex.R
R -d "valgrind --leak-check=full --track-origins=yes" -e 'testthat::test_local()'
```

- ~20× slower. Small leaks from R itself and readline are expected.
- `R CMD check` does **not** fail on valgrind findings: grep
  `pkg.Rcheck/tests/*.Rout` and `*-Ex.Rout` for `Invalid read`, `Invalid write`,
  `uninitialised`, `definitely lost`.
- Options go in `~/.valgrindrc` or `VALGRIND_OPTS` when using `--use-valgrind`.
- Compile with `-g -O0` (in `~/.R/Makevars`) before chasing "uninitialised
  value" reports: optimised builds produce false ones.
- Plain valgrind cannot see misuse *inside* R's heap pages. Build R with
  `--with-valgrind-instrumentation=2` (R-devel container
  `ghcr.io/r-hub/containers/valgrind` does this) and combine with gctorture.

## 5. ASAN and UBSAN

The reliable route is a sanitizer-instrumented R:

```bash
mkdir check && cp pkg_*.tar.gz check/
docker run --rm -v "$PWD/check:/check" ghcr.io/r-hub/containers/clang-asan:latest r-check
docker run --rm -ti -v "$PWD:/work" -w /work rocker/r-devel-san bash
#   then: RD CMD INSTALL . && RDscript -e 'testthat::test_local()'
```

(On Apple silicon add `--platform=linux/amd64`; start rocker sanitizer images
with `--cap-add=SYS_PTRACE`.)

Sanitizers catch what valgrind misses — stack and global overflows, signed
overflow, misaligned access — and UB in packages is common: coercing `NaN`/`Inf`
to `int`, passing `NA_INTEGER` to `size_t`, indexing with `x - 1` when `x` is
`NA`, shifts by an oversized count.

Options: `ASAN_OPTIONS='detect_leaks=1'` (LSan is on by default on Linux, not in
Apple clang's ASAN), `UBSAN_OPTIONS='print_stacktrace=1'`,
`-fno-sanitize=float-divide-by-zero` when using older compilers (R relies on
IEC 60559 division by zero), and `-fno-sanitize-recover=all` to stop at the
first report. Sanitizer findings do not always make `R CMD check` exit non-zero
— grep the check output for `ERROR: AddressSanitizer` / `runtime error`.

Per-package sanitizer flags in `~/.R/Makevars` only work with a matching R
build: `-fsanitize=address` must be part of the *compiler* specification so it
is used at link time, and the ASan runtime must also be in the R executable
(`MAIN_LDFLAGS = -fsanitize=address`). Against a normal R build this usually
fails at load with "ASan runtime does not come first".

## 6. Allocation profiling and speed

```r
bench::mark(r_version = cumsum(x), c_version = cumsum_c(x), iterations = 100)
bench::bench_memory(scale_c(x))
Rprofmem("mem.out"); out <- scale_c(x); Rprofmem(NULL)
profmem::readRprofmem("mem.out")      # or readLines() and parse
```

- `bench::mark()` also reports `mem_alloc`; both count R-heap allocations only,
  not `malloc`/`R_Calloc` inside C.
- Benchmark ALTREP and non-ALTREP inputs, and NA-heavy against NA-free.
- A C implementation that allocates one R object per element is slower than the
  R loop; compute the size up front. Reuse `CHARSXP`s (`SET_STRING_ELT(out, i,
  STRING_ELT(x, j))` allocates nothing).
- Keep benchmark scripts out of the package.

## 7. Debugging a crash

```bash
# ~/.R/Makevars -- debug symbols, no optimisation
CFLAGS = -g -O0
CXXFLAGS = -g -O0

R CMD INSTALL .
R -d lldb --vanilla        # or: R -d gdb --vanilla
#   run
#   library(pkg); pkg::fn(bad_input)
#   bt
```

- Set breakpoints **after** the DLL is loaded (`library(pkg)` then
  `break ffi_scale`); before that the shared object is not mapped.
- `R CMD INSTALL --debug` only turns on install *messages*, it does not change
  compiler flags (verified). Use `~/.R/Makevars`, or
  `MAKEFLAGS="CFLAGS=-g -O0" R CMD INSTALL .`.
- macOS: `R CMD INSTALL --dsym pkg` keeps symbols for lldb.
- `gdb -p <pid>` attaches to a live session; `R -d gdb --vanilla` plus the
  crashing input gets a core dump.
- "segfault from C stack overflow": add `R_CheckStack()` or a depth limit —
  `R_CheckStack()` is not available on every platform, so prefer removing the
  deep recursion (or counting depth yourself) rather than relying on the check
  alone.
- `nm -pg src/pkg.so` lists undefined (`U`) symbols: unexpected ones mean you
  call something outside the R API or available only on your platform.
- For thread problems: `helgrind`, ThreadSanitizer, and `-DTHREADCHECK` builds.

## 8. Continuous integration and the other CRAN checks

The mapping of tool → CI service is in **`ci-and-checks.md`**: how to set up the
R-hub workflow (`rhub::rhub_setup()`, `rhub::rhub_check()`, the platform list
with `rchk`, `valgrind`, `clang-asan`, `clang-ubsan`, `gcc-asan`, `m1-san`), how
to run the same containers locally with `docker run … r-check`, and the local
knobs (`R_GCTORTURE`, `VALGRIND_OPTS`, warning flags) that need no container.

What matters here: r-lib/actions' `check-standard` has **no** sanitizer,
valgrind or rchk job — it is the ordinary OS × R-version matrix. Those extra
checks only run if you add R-hub or the containers yourself.

Coverage of compiled code: `covr` instruments C with gcov when the package has
compiled code, so the standard `test-coverage.yaml` covers `src/` too.
