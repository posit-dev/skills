# Memory, garbage collection, and protection

Everything here is a hard rule. Protection bugs are the single largest source of
crash-and-corrupt bugs in R packages, and they fail silently on small inputs and
then crash on CRAN's checks. Reading the diff for them (see the passes in
`review-checklist.md`) plus rchk is how they get found; `gctorture` is not a
verification tool (see `testing-and-debugging.md`).

Source: Writing R Extensions §5.9.1 (handling the effects of garbage collection),
§5.9.13 (named objects and copying), §5.13 (external pointers), §6.1 (memory
allocation), §6.23.7 (attributes); and
[r-internals](https://hadley.github.io/r-internals/) (protection, memory).

## The model in one paragraph

R allocates from its own heap and collects garbage when it needs to. Any
allocation can trigger a collection at any point. A C local variable holding a
`SEXP` is invisible to the collector, so an object that is reachable only from C
locals can be freed underneath you. `PROTECT()` pushes an object on the pointer
protection stack; the collector treats everything reachable from that stack as
live. `UNPROTECT(n)` pops the top `n` entries. Protecting a container protects
everything reachable from it.

## The four rules

1. **Balance.** Every `PROTECT()` in a function must be matched by an
   `UNPROTECT()` before that function returns. A function may only unprotect what
   it protected itself. Unbalanced protection produces
   `stack imbalance in '.Call'` warnings and, worse, leaks that eventually
   overflow the (default 10,000 entry) protection stack.
2. **Caller protects arguments.** The caller keeps every argument alive for the
   full duration of the callee. Inside a `.Call` entry point, the incoming
   arguments are already protected by R, so you do not need to protect them —
   but you must protect them again if you rebind the variable.
3. **Return values are unprotected.** Anything you return from a function is
   unprotected on return; the caller protects it immediately. Never return
   something that is only protected by a stack frame that is going away without
   the corresponding `UNPROTECT` semantics in mind: the standard shape is
   `UNPROTECT(n); return ans;`.
4. **Assume every function allocates.** Any R API function or macro may
   allocate and therefore may trigger a collection — including ones that look
   like plain accessors. Do not reason about which calls "probably don't
   allocate".

   The mechanism behind the rule: a collection can only start inside an
   allocation (`Rf_allocVector()`, `Rf_cons()`, `Rf_install()`, `Rf_mkString()`,
   …). Plain accessors (`REAL()`, `TYPEOF()`, `STRING_ELT()`, `CAR()`) trigger
   none — except on an ALTREP input, where `REAL()`/`INTEGER()`/`DATAPTR`
   materialise the object and therefore allocate. That distinction is what makes
   hoisting a data pointer out of a loop safe when the accessor is one that
   cannot allocate — but it is never a licence to skip a `PROTECT()`, because
   the call you did not suspect is very often one that allocates.

## `PROTECT` protects the object, not the variable

```c
SEXP x = PROTECT(Rf_allocVector(INTSXP, n));   /* x's object is protected */
x = Rf_coerceVector(x, REALSXP);               /* the NEW object is NOT protected */
```

Fix by protecting the replacement in place of the old value, either by
assigning through `PROTECT()` and counting it:

```c
x = PROTECT(Rf_coerceVector(x, REALSXP));
UNPROTECT(1);
```

or, when a value is replaced repeatedly (loops, iterative coercion), with
`PROTECT_WITH_INDEX()` / `REPROTECT()`, which reuses the same stack slot so the
stack does not grow:

```c
PROTECT_INDEX ipx;
PROTECT_WITH_INDEX(x = Rf_eval(call, env), &ipx);
REPROTECT(x = Rf_coerceVector(x, REALSXP), ipx);
UNPROTECT(1);
```

`UNPROTECT_PTR()` is documented as dangerous (it unprotects an object from
anywhere in the stack, breaks with duplicates and with `PROTECT_WITH_INDEX`).
Do not use it.

## Do not solve GC with more PROTECT

The protection stack has a fixed size (10,000 by default). "It is not a good
idea to just PROTECT everything in sight and UNPROTECT several thousand objects
at the end." Prefer, in this order:

- **Store, don't protect.** Once an object is stored into a protected container
  (`SET_VECTOR_ELT`, `SET_STRING_ELT`, an attribute via `Rf_setAttrib`), the
  container keeps it alive. This is the idiomatic shape for a function that
  builds a result:

  ```c
  SEXP out = PROTECT(Rf_allocVector(VECSXP, n));
  for (R_xlen_t i = 0; i < n; ++i) {
    SEXP elt = Rf_allocVector(REALSXP, m);   /* only needs protection until stored */
    /* ... fill elt ... */
    SET_VECTOR_ELT(out, i, elt);             /* out now owns it */
  }
  UNPROTECT(1);
  return out;
  ```

  Isolation depth is constant: 1, whether `n` is 2 or 2,000,000.
- **Unprotect as soon as you are done.** A temporary needed for a few lines
  should be released right after use rather than at function exit.
- **A counter, not a running tally in your head.** Count the protections in a local
  variable (`int nprot = 0;`, incremented by each protect) and release them with
  one `UNPROTECT(nprot)` at every exit path. It is easy to audit, and it stays
  correct when a branch adds a protect. r-lib packages wrap this in
  `KEEP_N(x, &n_kept)` / `FREE(n_kept)`; see `style.md`.

## Error exits

`Rf_error()` does a `longjmp` and does **not** return. You do not need to
`UNPROTECT()` before erroring: R restores the protection stack on any non-local
transfer of control. Calls that can error or be interrupted therefore skip the
rest of your function — which is exactly why malloc'd memory, open files, and
locks need the treatment below.

## Non-R resources need `R_UnwindProtect`

Anything that is not R heap memory is **not** cleaned up by the unwind:

- `R_Calloc()`/`malloc()` memory must be freed, "including on error or user
  interrupt". `R_Free(p)` sets `p` to `NULL`, so double-free is hard.
- File handles, library handles, mutexes, and any C++ objects with destructors
  (a `longjmp` skips C++ destructors entirely).

Two ways to make that safe, in order of preference:

1. **Don't hold non-R resources across R API calls.** Copy into R vectors, or
   use `R_alloc()` scratch memory (below), or scope the `R_Calloc` block so
   nothing can throw inside it.
2. **Wrap the throwing region.** `R_UnwindProtect()` runs a cleanup callback on
   both normal and jumping exits and tells you which happened:

   ```c
   SEXP run(void *data) { /* may allocate, may Rf_error */ }

   void cleanup(void *data, Rboolean jump) {
     R_Free(scratch);                        /* must not itself longjmp */
   }

   SEXP out = R_UnwindProtect(run, data, cleanup, data, NULL);
   ```

   `R_ExecWithCleanup()` is the older variant that does not report whether the
   exit was a jump; prefer `R_UnwindProtect()`. `R_ToplevelExec()` runs code in
   a fresh top-level context (no handlers visible, blocks interrupts) — it is
   for finalizer-like work, not general error handling.

   From C++ the cleanup callback throws a C++ exception to unwind the C++ stack
   and then resumes R's `longjmp`. That needs a continuation token: create it
   with `R_MakeUnwindCont()`, `PROTECT()` it, pass it as the `cont` argument of
   `R_UnwindProtect()`, and call `R_ContinueUnwind(cont)` at the end of the
   cleanup. Plain C passes `R_NilValue`.

If the caller is an R function, an `on.exit(..., add = TRUE)` in the R wrapper
is often the cheapest way to release package-level state.

## Scratch memory: `R_alloc()` vs `R_Calloc()`

| | `R_alloc(n, size)` | `R_Calloc(n, type)` |
|---|---|---|
| Lifetime | until the `.Call` returns, or an error/interrupt | until `R_Free()` |
| Freed for you | yes | no — including on error |
| Zeroed | no (`S_alloc()` zeroes) | yes (`calloc`) |
| Use for | temporary buffers inside one call | state that outlives the call (external pointers) |
| Alignment | guaranteed for `double` only (`R_allocLD()` for `long double`) | as `malloc` |

Both signal an R error rather than returning `NULL` on failure, so no NULL checks
are needed. Do not mix pools: memory from `R_Calloc()`/`R_Realloc()` must go
back to `R_Free()`, never to `free()` or `strdup()`. The old unprefixed
`Calloc`/`Realloc`/`Free` macros were removed in R 4.5.0 — use the `R_` forms.

`R_alloc()` memory accumulates for the length of the call, so in a loop that
calls something allocating through `R_alloc` (notably `Rf_translateChar()` and
`Rf_translateCharUTF8()`, which return `R_alloc` memory) reclaim it per
iteration:

```c
void *vmax = vmaxget();
for (R_xlen_t i = 0; i < n; ++i) {
  const char *s = Rf_translateCharUTF8(STRING_ELT(x, i));
  /* use s */
  vmaxset(vmax);
}
```

`R_alloc()` is not thread-safe and must not be used off the main thread.
`alloca()` is not portable; use `R_alloc()`.

If the memory should be visible to R, returnable to R, or simply GC-managed,
allocate a `RAWSXP` and work inside `RAW(x)` instead of reaching for
`R_Calloc()`: you get GC lifetime (no finalizer, no leak on error) and suitable
alignment. Use `R_Calloc()` when the buffer must outlive the call with no R
home, or is too large for the R heap.

## State that outlives the call

R objects must not be cached in C `static`/global variables:

```c
static SEXP cache = NULL;          /* WRONG: unprotected, collected at any GC */
if (cache == NULL) cache = Rf_allocVector(...);
```

The GC does not know about that pointer and will free the object. Choose one of:

- **Installed symbols are safe to cache.** `Rf_install()` returns a symbol that
  lives in R's symbol table and is never collected. A `static SEXP sym;` filled
  once with `Rf_install("names")` is the one static-SEXP idiom that is correct
  (and it avoids repeated hashing in hot loops).

  ```c
  static SEXP sym_x = NULL;

  static void init_symbols(void) {
    if (!sym_x) {
      sym_x = Rf_install("x");
    }
  }
  ```

- **External pointers with finalizers** for native state (buffers, library
  handles, parsed structures). Put the pointer inside an ordinary R object — a
  list element or an attribute — because copying an R object does not duplicate
  its external pointers.

  ```c
  static void finalizer(SEXP xptr) {
    void *p = R_ExternalPtrAddr(xptr);
    if (p == NULL) {
      return;                        /* already cleared */
    }
    R_Free(p);
    R_ClearExternalPtr(xptr);        /* finalizer must not allocate or call R */
  }
  ```

  Use `R_RegisterCFinalizerEx(xptr, finalizer, TRUE)`. The `tag` slot is for a
  type marker, the `prot` slot for R-heap memory the pointer refers to. A
  saved-and-reloaded external pointer becomes `NULL`, so always check.
  Finalizers may run at almost any point, and the interpreter is not reentrant:
  free and clear, nothing more. If the cleanup has to run *R code*, use a weak
  reference instead: `R_MakeWeakRef(key, val, fin, onexit)` runs the R function
  `fin` when `key` is collected (`R_MakeWeakRefC()` takes a C finalizer).

- **`R_PreserveObject()` / `R_ReleaseObject()`** for an R object that must
  survive across `.Call`s with no R-level home. It is an internal list, less
  efficient than the protection stack, and "should be used sparingly".
  `R_PreserveObject()` itself allocates (so it can error out of memory), and
  `R_ReleaseObject()` searches that list linearly — preserving and releasing
  many objects degrades quadratically. For a large and changing set of objects,
  make one precious multi-set with `R_NewPreciousMSet(n)`, preserve the set
  itself, and add and remove members with `R_PreserveInMSet()` and
  `R_ReleaseFromMSet()`. You own the release: usually a finalizer or an
  `R_unload_<pkg>()` hook. Prefer giving the object an R-level home (a package
  environment, or an attribute on the object the caller keeps). Each
  `R_PreserveObject()` needs exactly one `R_ReleaseObject()`.

- **A package-level R environment** created in `.onLoad()` is the usual home
  for cached R objects in an r-lib style package: the object is reachable from R
  so the GC handles it, and you reach it from C with `Rf_eval()` or by passing
  it down from R.

If a DLL registers finalizers it must unregister them before unload, or R can
crash; see `R_unload_<pkg>()` in `package-integration.md`.

## Never modify your inputs

`.Call()` does not copy its arguments (`.C()` does). "Treat arguments you
receive through these interfaces as read-only." Before writing into an input:

```c
x = PROTECT(Rf_duplicate(x));                  /* full copy */
x = PROTECT(Rf_shallow_duplicate(x));          /* top level only, e.g. one element */
```

Prefer designing the entry point to allocate its own result and write there.

For in-place mutation of a result you allocated yourself, no duplication is
needed — it is unshared by construction. When the object may be shared (it came
from R, or you cached it), check before mutating:

```c
if (MAYBE_REFERENCED(x)) { ... }
if (MAYBE_SHARED(x)) { /* duplicate or bail */ }
```

The `NAMED`/`SET_NAMED` interface was replaced by reference counting in R 4.0.0
and must not be used. Use `MAYBE_REFERENCED()`, `NOT_SHARED()`,
`MAYBE_SHARED()`, `NO_REFERENCES()` and `MARK_NOT_MUTABLE()` (mark a shared
constant as never modifiable). `MARK_NOT_MUTABLE()` is the correct way to keep
an R-level cached constant from being mutated in place by R code.

## Write barrier and container internals

`SET_VECTOR_ELT()` and `SET_STRING_ELT()` are always real functions, never
inlined macros — that is what keeps the write barrier and the reference-count
accounting correct. Write through them, never by casting a list's memory:

- `VECTOR_ELT(x, i)` / `SET_VECTOR_ELT(x, i, v)`
- `STRING_ELT(x, i)` / `SET_STRING_ELT(x, i, charsexp)`
- `REAL(x)[i]`, `INTEGER(x)[i]`, `LOGICAL(x)[i]`, `COMPLEX(x)[i]`, `RAW(x)[i]`
  for atomic vectors only — these are fine to write **when `x` is unshared**,
  and they are the fast path r-lib code uses.

`STRING_PTR()`/`DATAPTR()`/`STDVEC_DATAPTR()` are non-API; use `STRING_PTR_RO()`
and `DATAPTR_RO()`. You can never write through a pointer into a `STRSXP` or
`VECSXP`'s element array.

## ALTREP and data pointers

Many vectors are compact ("ALTREP") representations: `1:n`, deferred strings,
mmapped vectors. `REAL(x)`/`INTEGER(x)`/`DATAPTR(x)` **materialize** them, which
is correct but can cost the full size of the vector. `REAL_RO`/`INTEGER_RO` give
a read-only pointer and still materialize.

- Element-wise: `INTEGER_ELT()`, `REAL_ELT()`, `SET_INTEGER_ELT()`, ...
- Block reads without materializing: `INTEGER_GET_REGION()`, `REAL_GET_REGION()`
  and friends, which fill a caller buffer and return the number of elements
  copied.
- `DATAPTR_OR_NULL()`, `INTEGER_OR_NULL()`, `REAL_OR_NULL()` return `NULL`
  instead of materializing — use them as a fast path and fall back to elements.
- Metadata: `REAL_NO_NA()`, `INTEGER_NO_NA()`, `..._IS_SORTED()`.

Two rules that bite in ordinary code:

- **Accessors are only valid for vectors of positive length.** A zero-length
  vector may yield a bogus pointer (for example `0x1`). Guard before
  `memcpy()`: `if (n > 0) memcpy(dst, src, n * sizeof(double));`
- **Hoist the pointer** (`const double *px = REAL(x);`) out of loops — it is a
  function call — but only where the vector is protected and no allocation
  happens in between. R's GC does not move objects, so a pointer into a
  protected vector stays valid for as long as the vector lives.

Factor columns are integer vectors: `INTEGER()` gives codes, not labels. Use
`Rf_asCharacterFactor()` for the labels and `Rf_nlevels()` for the level count.
