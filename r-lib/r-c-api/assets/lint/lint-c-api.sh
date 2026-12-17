#!/usr/bin/env bash
#
# lint-c-api.sh — the mechanical pass from the r-c-api review checklist.
#
# Runs the ast-grep rules in rules/ over C sources: the patterns in the r-c-api
# review checklist that a linter can see (the checklist's table names the item
# each rule encodes). A finding is a place to look, not a verdict: the
# protection and long-vector reading passes, and rchk, are still the real check.
#
# Usage (from the package root):
#   lint-c-api.sh [--json] [path ...]
#
#   path      Files or directories to scan (default: src/ if it exists, else
#             the current directory).
#   --json    ast-grep's compact JSON output.
#
# Exit status: 0 clean, 1 findings, 2 ast-grep is missing.
#
# This directory is self-contained — the script reads sgconfig.yml from its own
# directory — so it can be copied into a package and run from a make target or
# a CI job:
#   cp -r <skill>/assets/lint tools/lint-c-api
#   tools/lint-c-api/lint-c-api.sh src
# Add vendored sources (src/yyjson.c, src/rlang/) to `ignores` in the copy's
# sgconfig.yml rather than passing paths by hand.
#
# Needs ast-grep >= 0.25 (https://ast-grep.github.io):
#   brew install ast-grep
#   pip install ast-grep-cli
#   npm i -g @ast-grep/cli

set -o pipefail

case "${1:-}" in
  -h|--help) sed -n '2,30p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac

if ! command -v ast-grep > /dev/null 2>&1; then
  cat >&2 <<'EOF'
lint-c-api: ast-grep is not installed. Install it with one of:
  brew install ast-grep
  pip install ast-grep-cli
  npm i -g @ast-grep/cli
EOF
  exit 2
fi

scan=(scan)
paths=()
for arg in "$@"; do
  case "$arg" in
    --json|-j) scan+=(--json=compact) ;;
    *) paths+=("$arg") ;;
  esac
done

if [ "${#paths[@]}" -eq 0 ]; then
  if [ -d src ]; then paths=(src); else paths=(.); fi
fi

config=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/sgconfig.yml
if [ ! -f "$config" ]; then
  echo "lint-c-api: rules not found at $config" >&2
  exit 2
fi

out=$(mktemp)
ast-grep "${scan[@]}" --config "$config" "${paths[@]}" > "$out"
status=$?
cat "$out"
# ast-grep exits 0 when only warning-severity rules matched; any finding fails.
[ -s "$out" ] && status=1
rm -f "$out"
exit "$status"
