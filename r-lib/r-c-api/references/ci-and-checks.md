# Running the checks CRAN runs: R-hub and local tooling

`R CMD check --as-cran` on your laptop proves very little about C code. The
bugs CRAN's extra checks find — a missing `PROTECT`, a signed overflow, an
uninitialised read, a `long` that is 32 bits on Windows — need the tools in
`testing-and-debugging.md`, run on platforms you have not tried. This file is
about *where* to run them: the R-hub workflow for the compiled-code checks, and
the same r-hub containers locally when you want an answer without a round trip.

Checked against the live r-hub platform list
(`r-hub/actions/setup/platforms.json`, 36 platforms at the time of writing), the
`rhub` package source, the r-hub container images and the R-hub docs. Names
change: `rhub::rhub_platforms()` is the authority.

## The layers

| Layer | Runs | Catches |
|---|---|---|
| **r-lib/actions `check-standard`** | every push, 5 jobs: macOS release, Windows release, Linux devel/release/oldrel-1 | compiler and platform differences (`long`, `size_t`, `-Wstrict-prototypes`, CRAN's `Found no calls to: R_registerRoutines`) |
| **R-hub workflow** (`rhub.yaml`) — the main thing in this file | on demand: `rhub::rhub_check()`, or the Actions tab | the compiled-code checks: **rchk**, **valgrind**, **clang-asan**, **clang-ubsan**, **gcc-asan**, **m1-san**, plus `c23`, `lto`, `nold`, `noremap`, `donttest` |
| **the r-hub containers, locally** | when you want an answer now | the same containers by hand: `docker run … r-check` |

r-lib/actions' `check-standard` includes **no** sanitizer, valgrind or rchk job.
R-hub is where those live; that is the whole reason to set it up. R-hub also
fails the job when those tools find something (see §6 for why that is not
automatic).

## 1. Set up the R-hub workflow once

```r
rhub::rhub_setup()    # writes .github/workflows/rhub.yaml
git add .github && git commit -m "Add R-hub workflow" && git push
rhub::rhub_doctor()   # checks PAT scopes, that the workflow is on the default
                      # branch, enabled, and current
```

- **The package must be at the root of the git repository.** `rhub_setup()`
  errors otherwise (`check_rpkg_root()`); a package in a subdirectory can still
  be checked by hand with the containers (§4).
- `rhub_setup()` downloads
  `https://raw.githubusercontent.com/r-hub/actions/v1/workflows/rhub.yaml` and
  writes it to `.github/workflows/rhub.yaml`. Re-run it (or
  `rhub_setup(overwrite = TRUE)`) to update the file after r-hub changes it.
- **The workflow must be on the default branch** — `rhub_doctor()` checks that;
  `rhub_check()` dispatches on your *current* branch, so the file has to be
  committed there too.
- **You need a GitHub PAT with the `repo` scope** (not `workflow`), reachable
  through `gitcreds` (or `GITHUB_PAT`). `rhub_doctor()` tells you if the scopes
  are wrong.
- **You do not need to create the `RHUB_TOKEN` secret** the workflow mentions.
  The r-hub actions document that input as "Not used currently".
- Re-running `rhub_setup(overwrite = TRUE)` overwrites local edits to
  `rhub.yaml` (including a `schedule:` you add — see below).

## 2. Trigger it

**From R** — dispatches the workflow through the GitHub API:

```r
rhub::rhub_platforms()                # the list, with CRAN names as aliases
rhub::rhub_check(platforms = c("rchk", "valgrind", "clang-asan",
                               "clang-ubsan", "gcc-asan", "m1-san"))
```

`rhub_check(gh_url, platforms, r_versions, branch)`; `r_versions` is not
implemented yet. Results appear in the Actions run log (the call prints the URL)
and as build artifacts.

**From the web UI** — Actions → *R-hub* → *Run workflow* → `config`. The
`config` input is a comma-separated list of platform names or aliases, or a JSON
string `{"platforms": [{"name": "ubuntu-release", "r-version": "release"}]}`.
The default is `linux,windows,macos`.

**On a schedule.** The shipped `rhub.yaml` is `workflow_dispatch` **only** — no
`push`, no `schedule`. To run the compiled-code checks weekly, add a trigger and
a fallback config (a scheduled run has no `inputs`, so `config` would be empty):

```yaml
on:
  workflow_dispatch:
    inputs:        # keep the three inputs from the file as they are
      ...
  schedule:
    - cron: '0 6 * * 1'          # Mondays, 06:00 UTC

jobs:
  setup:
    runs-on: ubuntu-latest
    steps:
    - uses: r-hub/actions/setup@v1
      with:
        config: ${{ github.event.inputs.config || 'rchk,valgrind,clang-asan,clang-ubsan,gcc-asan,m1-san' }}
      id: rhub-setup
```

(Leave the rest of the file alone. `rhub_setup(overwrite = TRUE)` will drop
these edits.) Adding a `schedule:` is the recommended way to run these checks
periodically — not a second workflow.

## 3. The platforms that matter for C

The live list (from `r-hub/actions/setup/platforms.json`) has 36 entries. The
ones a package with C code should run, and what each actually does:

| Platform | CRAN name | What it is |
|---|---|---|
| `rchk` | rchk | static PROTECT analysis of the compiled code — **the** protection-bug finder |
| `valgrind` | valgrind | `R CMD check --use-valgrind` in an R built for valgrind; `VALGRIND_OPTS="--track-origins=yes --leak-check=full"` |
| `clang-asan` | clang-ASAN / clang-UBSAN | one job covering both: R built with `-fsanitize=address,undefined -fno-sanitize=float-divide-by-zero -fno-sanitize=alignment -fsanitize=pointer-overflow -fsanitize=signed-integer-overflow`; `ASAN_OPTIONS="detect_leaks=0:alloc_dealloc_mismatch=0"`, `UBSAN_OPTIONS="print_stacktrace=1"` |
| `clang-ubsan` | clang-UBSAN | UBSAN only, `-fsanitize=undefined -fno-sanitize=function` |
| `gcc-asan` | gcc-ASAN / gcc-UBSAN | GCC ASAN+UBSAN (`ASAN_OPTIONS='detect_leaks=0'`), and it also sets **CRAN's fedora-gcc check environment**: `_R_CHECK_FF_CALLS_=registration`, `_R_CHECK_NATIVE_ROUTINE_REGISTRATION_=true`, `_R_CHECK_PRAGMAS_=true`, `_R_CHECK_COMPILATION_FLAGS_=true`, `_R_CHECK_SHLIB_OPENMP_FLAGS_=true` |
| `m1-san` | M1-SAN | macOS arm64 sanitizer check (not a container) |
| `c23` | C23 | compiles the C sources in C23 mode |
| `lto` | LTO | link-time optimisation, finds type mismatches across translation units |
| `nold` | noLD | R built without `long double` |
| `noremap` | noRemap | C/C++ compiled with `R_NO_REMAP` (deprecated) |
| `donttest` | donttest | runs `\donttest` examples |
| `gcc16`, `clang23`, `ubuntu-clang`, `ubuntu-gcc16` | devel gcc / clang | plain `R CMD check` with newer compilers |
| `ubuntu-release`, `ubuntu-next`, `windows`, `macos`, `macos-arm64`, `linux` | release/patched | ordinary platforms; `linux`/`windows`/`macos` are native runners |

The containers page marks a few of these deprecated (`c23`, `noremap`, `clang16`–
`clang22`, `gcc13`–`gcc15`) even though they are still in the platform list -
check `rhub::rhub_platforms()` before relying on one.

Two things to take from the container configurations:

1. **Both sanitizer containers switch leak detection off**
   (`ASAN_OPTIONS='detect_leaks=0'`), because R itself leaks. Leaks are
   `valgrind`'s job, or a local ASAN build with
   `ASAN_OPTIONS=detect_leaks=1`.
2. **Compilation is `-O3 -Wall -pedantic`** in the gcc/clang containers, plus
   `-Wp,-D_FORTIFY_SOURCE=3`. The fedora-gcc config's
   `_R_CHECK_COMPILATION_FLAGS_KNOWN_` whitelists `-Werror=format-security`,
   `-Werror=implicit-function-declaration` and `-Wp,-D_FORTIFY_SOURCE=3` -
   the flags CRAN's compiler adds and will not complain about. Warnings you
   never see at `-O0` appear there.

## 4. Run the same checks locally

When you do not want to wait for a dispatch, the same images run under Docker.
Put a **source tarball** in a directory mounted at `/check`:

```bash
R CMD build . && mkdir -p check && cp pkg_*.tar.gz check/
docker run --rm -v "$PWD/check:/check" ghcr.io/r-hub/containers/rchk:latest r-check
```

- `r-check` installs the package's dependencies (with system requirements),
  runs the check, and leaves the result in `check/<pkg>.Rcheck`.
- **`r-check` fails on findings** in the sanitizer and valgrind images: the
  scripts grep the `.Rout` files for `AddressSanitizer` /
  `UndefinedBehaviorSanitizer` (sanitizers) or `^==[0-9]+==\s*at` (valgrind)
  and `exit 1`. A green run means clean, unlike bare `R CMD check --use-valgrind`
  which never fails on valgrind output.
- The images set their own `CHECK_ARGS` (e.g. valgrind:
  `--use-valgrind --extra-arch --no-stop-on-test-error`; gcc-asan:
  `--no-manual --no-build-vignettes`). Override with
  `-e CHECK_ARGS="--as-cran --no-manual"`.
- **Apple silicon**: add `--platform=linux/amd64`; Docker emulates x86_64, which
  is 5–10× slower.
- **Interactive debugging**: start `bash` instead of `r-check`, then
  `R -q -e "pak::pkg_install('deps::.', dependencies = TRUE)"` from the
  extracted package directory.
- **Several R versions**: `centos7` has several; `-e R_VERSION=3.6.3`.
- Valgrind suppressions: the GHA `run-check` action reads
  `tools/valgrind.supp` and `inst/valgrind.supp` from your package; locally keep
  the container's options and append yours:
  `-e VALGRIND_OPTS="--track-origins=yes --leak-check=full --suppressions=/check/pkg/tools/valgrind.supp"`.

A loop over the set you care about:

```bash
for c in rchk valgrind clang-asan clang-ubsan gcc-asan; do
  echo "== $c"
  docker run --rm --platform=linux/amd64 -v "$PWD/check:/check" \
    "ghcr.io/r-hub/containers/$c:latest" r-check || echo "FAILED: $c"
done
```

`rchk` is the odd one out: `r-check` there prints rchk's report for each
`.c`/`.cpp` file rather than a `R CMD check` summary — read the report against
the patterns in `review-checklist.md`.

## 5. Local tooling that needs no container

- **The same warning flags.** The containers compile with `-O3 -Wall -pedantic`;
  R's own default `CFLAGS` already carry `-Wall -g -O2` (verified on R 4.6.1).
  Put the container's flags in `~/.R/Makevars` while working on C:

  ```
  CFLAGS = -O3 -Wall -pedantic -g
  ```
  Add `-Wstrict-prototypes -Wconversion` to see what CRAN's clang builds will
  say, but expect noise from R's own headers; never ship `-Werror`.
- **`gcc -fanalyzer`** (GCC 10+) and `clang --analyze` / `scan-build` can find
  double-free and uninitialised-use paths in your own `.c` files. Neither is
  used by CRAN, both are noisy with R's macros; a `PKG_CFLAGS = -fanalyzer`
  experiment on one file is the cheap way to try it.
- **gctorture in the test suite**, without changing the code. Use a large step:
  `step = 1` (a full collection per allocation) is impractically slow even for
  one call and is not how protection bugs get found — that is rchk plus the
  reading pass in `review-checklist.md`.

  ```bash
  R_GCTORTURE=25 R_GCTORTURE_WAIT=100 Rscript -e 'testthat::test_local()'
  R CMD check --use-gct pkg_*.tar.gz                   # examples + tests
  ```
  `R_GCTORTURE`, `R_GCTORTURE_WAIT` and `R_GCTORTURE_INHIBIT_RELEASE` map to
  `gctorture2()`'s arguments (verified in `?gctorture`).
- **valgrind locally** (Linux; not on macOS): `R CMD check --use-valgrind`, or
  `R -d "valgrind --leak-check=full --track-origins=yes" --vanilla`. Compile with
  `-g -O0` first or you will chase false "uninitialised value" reports. Remember
  it never fails the check — grep for `Invalid read`, `definitely lost`.
- **ASAN/UBSAN locally** requires an R built with the sanitizers; a normal R
  cannot load a `-fsanitize=address` package ("ASan runtime does not come
  first"). Use the container, or `rocker/r-devel-san`.
- **`rchk` locally** needs LLVM and a wllvm-based build; the `rchk` container
  wraps all of it. Use the container.
- **Fuzzing** (advanced, rarely needed): r-lib/actions carries a ClusterFuzzLite
  setup (`cflite_build.yml`, `cflite_pr.yml`, `.clusterfuzzlite/`) that fuzzes C
  entry points under ASAN, but it needs a libFuzzer harness in the package and a
  clear separation between the C code and R's GC.

## 6. If you want the checks on every push

R-hub's workflow is dispatch-driven, so it runs when you ask, not on every
commit. Writing your own workflow is not the way around that — add a `schedule:`
or `push:` trigger to `rhub.yaml` as in §2 instead. It keeps the platform list,
the non-container platforms (`m1-san`, Windows, macOS) and, most importantly,
r-hub's failure gates.

Those gates are the part an own workflow loses: `r-lib/actions/check-r-package`
fails only when `R CMD check` reports an error or warning, so an rchk complaint,
a valgrind invalid read, or a UBSAN report that did not abort passes with a green
tick. r-hub's `run-check` action greps for them (valgrind `ERROR SUMMARY`, UBSAN
`SUMMARY: UndefinedBehaviorSanitizer:` / `runtime error:`, rchk's `.bcheck`
`[XX]` lines, two benign ones filtered out) and fails the job. If you do write
your own container job — `container: ghcr.io/r-hub/containers/<name>:latest`
with `r-lib/actions/check-r-package@v2` — add that gate yourself:

```yaml
      - name: Fail on sanitizer / valgrind findings
        if: ${{ always() }}
        run: |
          Rscript -e '
            pats <- c("==[0-9]+== ERROR SUMMARY: [1-9][0-9]* error",
                      "SUMMARY: UndefinedBehaviorSanitizer:", "runtime error:")
            lines <- unlist(lapply(dir("check", recursive = TRUE, pattern = "[.]Rout$",
                               full.names = TRUE), readLines, warn = FALSE))
            hits <- grep(paste(pats, collapse = "|"), lines, value = TRUE)
            if (length(hits)) { cat(hits, sep = "\n"); quit(status = 1) }
          '
```

You will also have to install dependencies yourself
(`pak::pkg_install(c("deps::.", "any::rcmdcheck"))`), and the containers-only
matrix cannot reach `m1-san`.

## 7. A workable routine

1. Every push: `check-standard` (r-lib/actions) — the ordinary matrix.
2. Weekly, or before a release: `rhub::rhub_check(platforms = c("rchk",
   "valgrind", "clang-asan", "clang-ubsan", "gcc-asan"))`, or the `schedule:`
   from §2. `rchk` and `valgrind` are the two that find protection and memory
   bugs; the sanitizers find UB.
3. Before each CRAN submission: add `m1-san`, `c23`, `lto`, `nold`, `donttest`
   and the devel-compiler platforms — the ones you never run locally.
4. Fix what they find in the code, not by weakening the check: no
   `--no-tests`, no blanket valgrind suppressions, no `-Wno-` flags in
   `src/Makevars`.
