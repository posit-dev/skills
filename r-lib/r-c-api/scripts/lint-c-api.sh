#!/usr/bin/env bash
#
# lint-c-api.sh — the mechanical pass from the r-c-api review checklist.
#
# Checks C sources for the patterns in references/review-checklist.md that a
# linter can see: LENGTH() on vectors, PROTECT() inside a loop, static SEXP
# caches, NA_REAL comparisons, CRAN-flagged libc calls, non-API entry points,
# SET_STRING_ELT() fed a STRSXP, a non-literal error format string, and more.
#
# It is the cheap pass, not the whole review: protection bugs still need the
# reading passes in references/review-checklist.md plus rchk
# (references/testing-and-debugging.md). A finding is a place to look, not a
# verdict.
#
# Usage:
#   scripts/lint-c-api.sh [--json] [path ...]
#
#   path        Files or directories to scan (default: src/ if it exists,
#               else the current directory). Vendored third-party sources such
#               as src/yyjson.c are yours to exclude: pass the paths you own.
#   --json      Machine-readable output (ast-grep's compact JSON; one JSON
#               object per line from the fallback).
#
# Exit status: 0 clean, 1 findings, 2 usage or setup error.
#
# Uses ast-grep (https://ast-grep.github.io, `brew install ast-grep`) when it
# is on PATH; that is the whole ruleset, and the C patterns need the tree-sitter
# parse so comments and string literals never match. Without ast-grep it falls
# back to grep over comment-stripped sources, which covers only the
# token-level rules listed in FALLBACK below.

set -uo pipefail

usage() {
  sed -n '2,27p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

json=0
paths=()
for arg in "$@"; do
  case "$arg" in
    --json|-j) json=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "lint-c-api: unknown option: $arg" >&2; usage >&2; exit 2 ;;
    *) paths+=("$arg") ;;
  esac
done

skill_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
config="$skill_dir/assets/lint/sgconfig.yml"
if [ ! -f "$config" ]; then
  echo "lint-c-api: rules not found at $config" >&2
  exit 2
fi

if [ "${#paths[@]}" -eq 0 ]; then
  if [ -d src ]; then paths=(src); else paths=(.); fi
fi

# ---------------------------------------------------------------------------
# ast-grep: the full ruleset
# ---------------------------------------------------------------------------

if command -v ast-grep > /dev/null 2>&1; then
  args=(scan --config "$config")
  [ "$json" -eq 1 ] && args+=(--json=compact)
  out=$(mktemp)
  ast-grep "${args[@]}" "${paths[@]}" > "$out"
  status=$?
  cat "$out"
  findings=0
  if [ ! -s "$out" ] && [ "$status" -ne 0 ]; then
    # nothing on stdout but a non-zero exit: ast-grep could not run
    rm -f "$out"
    exit 2
  elif [ "$status" -ne 0 ]; then
    findings=1
  elif [ -s "$out" ]; then
    # ast-grep exits 0 when only warning-severity rules matched; any output
    # other than an empty JSON array is a finding.
    if [ "$json" -eq 1 ]; then
      grep -qx '\[\]' "$out" || findings=1
    else
      findings=1
    fi
  fi
  rm -f "$out"
  exit "$findings"
fi

# ---------------------------------------------------------------------------
# Fallback: grep over comment-stripped sources (no ast-grep)
# ---------------------------------------------------------------------------

echo "lint-c-api: ast-grep not found; running the token-level grep fallback." >&2
echo "            Install ast-grep for the full ruleset: brew install ast-grep" >&2

# rule id|message|extended regex (applied to comment- and literal-stripped text)
FALLBACK=(
  "length-on-vector|LENGTH() returns int and errors on long vectors: use XLENGTH() with R_xlen_t|(^|[^A-Za-z0-9_])(LENGTH|Rf_length)[[:space:]]*\("
  "static-sexp|static SEXP: symbols only, or R_PreserveObject() it and release on unload|^[[:space:]]*static[[:space:]].*(SEXP|r_obj)[[:space:]]*\*?[[:space:]]*[A-Za-z_][A-Za-z0-9_]*[[:space:]]*(=|;|\[)"
  "na-comparison|comparing a double to NA_REAL is never true: use ISNAN() or ISNA()|(==|!=)[[:space:]]*NA_REAL|NA_REAL[[:space:]]*(==|!=)"
  "r-predicates|Rf_isNumeric()/Rf_isVector()/Rf_isFrame() do not match TYPEOF: use switch (TYPEOF(x))|(^|[^A-Za-z0-9_])(Rf_isNumeric|Rf_isVector|Rf_isFrame)[[:space:]]*\("
  "libc-banned|CRAN-flagged libc call: use Rprintf, Rf_error, R's RNG (GetRNGstate/unif_rand)|(^|[^A-Za-z0-9_])(printf|fprintf|vprintf|vfprintf|sprintf|vsprintf|puts|fputs|putchar|putc|fputc|rand|srand|random|srandom|abort|exit|_Exit|system)[[:space:]]*\("
  "non-api-entry-point|non-API entry point: may change or disappear; see references/r-api-cookbook.md|(^|[^A-Za-z0-9_])(ATTRIB|SET_ATTRIB|SET_TYPEOF|SETLENGTH|TRUELENGTH|IS_S4_OBJECT|SET_OBJECT|NAMED|SET_NAMED|LEVELS|ENCLOS|SET_ENCLOS|BODY|SET_BODY|FORMALS|SET_FORMALS|CLOENV|SET_CLOENV|PRVALUE|PRCODE|PRENV|STRING_PTR|VECTOR_PTR|DATAPTR|MARK_NOT_MUTABLE|Rf_allocSExp|Rf_findVar|Rf_findVarInFrame|Rf_findVarInFrame3|R_lsInternal|R_lsInternal3|Rf_GetOption)([^A-Za-z0-9_]|$)"
)

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/strip.awk" <<'AWK'
# Blank out C comments and string/char literals, keeping every line and column.
{
  out = ""; i = 1; L = length($0)
  while (i <= L) {
    c = substr($0, i, 1)
    c2 = (i < L) ? substr($0, i + 1, 1) : ""
    if (block) {
      if (c == "*" && c2 == "/") { out = out "  "; i += 2; block = 0 }
      else { out = out " "; i++ }
      continue
    }
    if (instr) {
      if (c == "\\") { out = out "  "; i += 2; continue }
      out = out " "
      if (c == "\"") { instr = 0 }
      i++
      continue
    }
    if (inchr) {
      if (c == "\\") { out = out "  "; i += 2; continue }
      out = out " "
      if (c == "'") { inchr = 0 }
      i++
      continue
    }
    if (c == "/" && c2 == "/") { while (i <= L) { out = out " "; i++ } break }
    if (c == "/" && c2 == "*") { out = out "  "; i += 2; block = 1; continue }
    if (c == "\"") { out = out " "; i++; instr = 1; continue }
    if (c == "'") { out = out " "; i++; inchr = 1; continue }
    out = out c; i++
  }
  print out
}
AWK

json_escape() {
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

findings=0
while IFS= read -r file; do
  awk -f "$tmp/strip.awk" "$file" > "$tmp/stripped"
  for entry in "${FALLBACK[@]}"; do
    id=${entry%%|*}
    rest=${entry#*|}
    msg=${rest%%|*}
    pat=${rest#*|}
    while IFS= read -r hit; do
      [ -z "$hit" ] && continue
      lineno=${hit%%:*}
      lineno=${lineno:-0}
      text=$(sed -n "${lineno}p" "$file")
      findings=1
      if [ "$json" -eq 1 ]; then
        printf '{"ruleId":"%s","file":"%s","line":%s,"message":"%s","text":"%s"}\n' \
          "$id" "$(json_escape "$file")" "$lineno" "$(json_escape "$msg")" "$(json_escape "$text")"
      else
        printf '%s:%s: %s [%s]\n' "$file" "$lineno" "$text" "$id"
        printf '  %s\n' "$msg"
      fi
    done < <(grep -nE -e "$pat" "$tmp/stripped" 2> /dev/null)
  done
done < <(find "${paths[@]}" -type f \( -name '*.c' -o -name '*.h' \) 2> /dev/null | sort)

if [ "$findings" -eq 0 ]; then
  echo "lint-c-api: no findings (token-level fallback rules only)." >&2
fi
exit "$findings"
