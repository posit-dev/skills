# R Package Development Skills

Skills for R package developers working with the r-lib ecosystem and modern R package development workflows.

## Available Skills

### `r-package-development`

R package development with devtools, testthat, and roxygen2. Use when the user is working on an R package, running tests, writing documentation, or building package infrastructure. Covers key commands, coding conventions, testing, documentation, and NEWS.md practices.

**Organization**: Single comprehensive SKILL.md file.

### `r-tidyverse-style`

Review and clean up R package code using the [tidyverse style guide](https://style.tidyverse.org/), with a focus on code largely written by LLMs. Separates mechanical formatting from behavior-sensitive refactors, checks against the package's existing conventions, and includes concise, chapter-cited rules for syntax, functions, files, documentation, and errors. Recommends optional [Air](https://posit-dev.github.io/air/) for scoped formatting, with `jarl` and `ry` as optional lint and type checks.

**Resources**: [Tidyverse style guide](https://github.com/tidyverse/style) (summarized, not copied).

### `r-testthat`

Best practices for writing R package tests using testthat version 3+. Use when writing or modifying tests for R packages, organizing test files and fixtures, creating snapshot tests, mocking external dependencies, or following BDD patterns with describe/it.

**Organization**: Uses progressive disclosure with reference files. Core workflows load automatically from SKILL.md, while specialized topics (BDD, snapshots, mocking, fixtures, advanced topics) load only when needed from the `references/` directory.

**Resources**: This skill synthesizes guidance from:
- [R Packages: Testing Basics](https://r-pkgs.org/testing-basics.html)
- [R Packages: Testing Design](https://r-pkgs.org/testing-design.html)
- [R Packages: Testing Advanced](https://r-pkgs.org/testing-advanced.html)
- [testthat 3.0.0 release notes](https://tidyverse.org/blog/2020/10/testthat-3-0-0/)
- [testthat 3.1 release notes](https://tidyverse.org/blog/2021/10/testthat-3-1/)
- [testthat 3.2.0 release notes](https://tidyverse.org/blog/2023/10/testthat-3-2-0/)
- [testthat 3.3.0 release notes](https://tidyverse.org/blog/2025/11/testthat-3-3-0/)
- testthat package documentation

### `r-cli`

Comprehensive guidance for using the cli R package for command-line interface styling, semantic messaging, and user communication. Use when formatting console output with inline markup, displaying errors/warnings/messages with `cli_abort()`/`cli_warn()`/`cli_inform()`, showing progress indicators, creating semantic CLI elements, applying themes, handling pluralization, or working with ANSI strings and hyperlinks.

**Organization**: Uses progressive disclosure with reference files. Core workflows and inline markup patterns load from SKILL.md, while specialized topics (progress indicators, theming, advanced features, pluralization) load only when needed from the `references/` directory.

**Resources**: This skill synthesizes guidance from:
- [cli package documentation](https://cli.r-lib.org/)
- cli vignettes and function reference

### `r-cli-app`

Build command-line apps in R using the Rapp package. Use when creating a CLI tool in R, adding argument parsing to an R script, turning an R script into a command-line app, or shipping CLIs in an R package. Also covers shebang scripts, the `exec/` directory in R packages, and subcommand-based R tools.

**Organization**: Uses progressive disclosure with reference files. Core workflows load from SKILL.md, while advanced topics load only when needed from the `references/` directory.

### `r-cran-extrachecks`

Prepare R packages for CRAN submission by checking for common ad-hoc requirements not caught by `devtools::check()`. Use when preparing a package for first CRAN release, preparing updates for resubmission, reviewing packages for CRAN compliance, or responding to CRAN reviewer feedback.

**Organization**: Single comprehensive SKILL.md file combining standard checklist with detailed guidance. Covers documentation requirements (`@return`, `@examples`), DESCRIPTION field standards (Title/Description formatting, quoting conventions), URL validation, suggested package handling, and administrative requirements (copyright holder, LICENSE year).

**Resources**: This skill synthesizes guidance from:
- [DavisVaughan/extrachecks](https://github.com/DavisVaughan/extrachecks)
- `usethis::use_release_issue()` checklist
- Common CRAN rejection reasons

### `r-lifecycle`

Guidance for managing R package lifecycle according to tidyverse principles using the lifecycle package. Use when setting up lifecycle infrastructure in a package, deprecating functions or arguments, renaming functions/arguments, superseding functions, or marking functions as experimental.

**Organization**: The `SKILL.md` file provides step-by-step instructions for common lifecycle management tasks, while the `references/` directory includes detailed reference materials on lifecycle stages.

**Resources**: This skill synthesizes guidance from:
- [lifecycle package documentation](https://lifecycle.r-lib.org/)
- lifecycle vignettes: "Stages", "Communicate", and "Manage"
- [R Packages: Lifecycle](https://r-pkgs.org/lifecycle.html)

### `r-mirai`

Comprehensive guidance for async, parallel, and distributed computing in R using the mirai package. Use when running R code asynchronously or in parallel, fixing dependency-passing mistakes, setting up local or remote daemon pools, converting code from future or parallel, using `mirai_map()` for parallel mapping, integrating async tasks with Shiny via `ExtendedTask`, or configuring cluster/HPC computing.

**Organization**: Single comprehensive SKILL.md file covering all major topics — explicit dependency passing (`.args` vs `...`), daemon setup and compute profiles, `mirai_map`, `everywhere`, error handling, Shiny/promises integration, remote/HPC launchers, RNG, debugging, and nested parallelism.

**Resources**: This skill synthesizes guidance from:
- [mirai package documentation](https://mirai.r-lib.org/)
- [mirai GitHub repository](https://github.com/r-lib/mirai)

### `r-c-api`

Write, review, and debug C code in R packages in the style of r-lib packages. Use when adding compiled code to a package, writing or fixing `.Call` entry points and native routine registration, handling PROTECT/GC safety, long vectors, ALTREP, character encodings, interrupts, or RNG, deciding between plain C, cpp11, and Rcpp, or validating `src/` with rchk, gctorture, valgrind, and sanitizers.

**Organization**: Uses progressive disclosure with reference files. `SKILL.md` is an index that routes the agent to the reference it needs before editing; the substance lives in `references/`:

- `memory-and-gc.md` — the GC model, protection rules and idioms, scratch memory, state that outlives a call, external pointers and finalizers
- `r-api-cookbook.md` — entry points, types, vectors, strings and encoding, lists, calling R from C, errors, interrupts, RNG, Rmath and numerical code, and the non-API replacement table
- `package-integration.md` — `src/` layout, `init.c` registration, `Makevars`, C standards, portability rules, threads, cross-package C APIs (including cli's progress bar C API), and a complete worked example
- `style.md` — the recommended plain-C conventions first (layout, naming, protection counting, errors, globals, formatting), then the rlang/vctrs dialect (`r_obj*`, `KEEP`/`FREE`, `r_abort`, shelter objects, clang-format); `assets/clang-format` holds the formatter config
- `r-version-compat.md` — supporting an older R floor: C99∩C23 rules, `R_VERSION` guards and backport shims, a table of version floors per entry point, version-independent spellings, and testing on the old R
- `testing-and-debugging.md` — the edge-case matrix, rchk, gctorture, valgrind, ASAN/UBSAN, profiling, debuggers
- `ci-and-checks.md` — the CI layers, setting up the R-hub workflow (`rhub_setup()`/`rhub_check()`) and running it on a schedule, the R-hub platform table for the compiled-code checks, running the r-hub containers locally with `r-check`, and local knobs (`R_GCTORTURE`, `VALGRIND_OPTS`, warning flags)
- `review-checklist.md` — 51 bug patterns with fixes, plus a mechanical grep pass
- `cpp-alternatives.md` — when to reach for `cpp11`, `Rcpp`, or `extendr`

**Tooling**: `assets/lint/lint-c-api.sh` runs the mechanical pass over `src/` — the ast-grep rules in `assets/lint/rules/`, which need [ast-grep](https://ast-grep.github.io) — and prints the checklist section behind each finding. The directory is self-contained, so a package can copy it into `tools/lint-c-api` and run it from its own `make` target or CI instead of depending on the skill.

**Resources**: This skill synthesizes guidance from:
- Writing R Extensions: "Creating R packages", "System and foreign language interfaces", "The R API", and "Debugging"
- [r-internals](https://hadley.github.io/r-internals/) ([hadley/r-internals](https://github.com/hadley/r-internals)): a Quarto book documenting R's C API entry point by entry point, with each entry point's API status (API, experimental, embedding, non-API), R version floor, protection and error behaviour, and the traps that go with it
- R NEWS for 4.5.0 and 4.6.0 and the installed headers of R 2.15.3–4.6.1 (the C API tightening of 2024–2026, and the version floors in `r-version-compat.md`)
- Tomas Kalibera's [Common PROTECT errors](https://blog.r-project.org/posts/common-protect-errors/) and the [rchk](https://github.com/kalibera/rchk) documentation
- [R-hub](https://github.com/r-hub/rhub) platforms for rchk, valgrind and the sanitizers, the [r-hub containers](https://r-hub.github.io/containers/), and the [r-hub actions](https://github.com/r-hub/actions) workflow and platform list
- The `src/` of [r-lib/rlang](https://github.com/r-lib/rlang), [r-lib/vctrs](https://github.com/r-lib/vctrs), and [r-lib/cli](https://github.com/r-lib/cli)
- [r-lib/rray](https://github.com/r-lib/rray): its `AGENTS.md` and sources for the per-feature C file layout, the diff reading passes (protection, long vectors), the long-vector test recipe, and the `assets/clang-format` config tuned to match `air format .`

### `r-cran-status`

Look up an R package's live status on cran.r-project.org — submission/review state (queue, human review, waiting, archived, past version's fate) or `R CMD check` results (OK/NOTE/WARN/ERROR per platform). Use when asked whether a package/version was accepted, rejected, archived, or is passing CRAN checks.

**Organization**: Single comprehensive SKILL.md file covering both submission-status lookups (incoming queue, reviewer folders, archive) and check-results lookups (per-platform check_results pages).

**Resources**: This skill queries CRAN directly:
- [cran.r-project.org/incoming](https://cran.r-project.org/incoming/)
- [cran.r-project.org check results](https://cran.r-project.org/web/checks/)
- [CRAN Archive](https://cran.r-project.org/src/contrib/Archive/)

### `alt-text`

Generate and improve accessible alt text for data visualizations and images in R packages and Quarto documents. Use when adding, improving, or auditing alt text for figures in a pkgdown site or `.qmd` files.

**Organization**: Uses progressive disclosure with reference files. The main skill detects the project type (pkgdown vs. Quarto) and loads the relevant reference. References cover pkgdown-specific workflows and Quarto-specific workflows separately.

**Note**: This skill lives at the repo root (`alt-text/`) and is shared: it is registered under both the `r-lib` and `quarto` plugins since it covers both pkgdown sites and Quarto documents.

## Potential Skills

This category could include skills for:

- Package structure and organization
- Dependencies and NAMESPACE management
- Continuous integration setup
- Version control workflows for packages
- Documentation websites (pkgdown)

## Contributing

See the main [CONTRIBUTING.md](../CONTRIBUTING.md) for guidelines on adding new skills to this category. We encourage you to use [Anthropic's skill-creator](https://github.com/anthropics/skills) when building new skills.
