#!/bin/bash
# The tests on Datacircle's API itself, some 20 calls: tests/live.sh [vim]
cd "$(dirname "$0")/.." || exit 1
VIM=${1:-vim}
OUT=$(mktemp)
trap 'rm -f "$OUT"' EXIT
DATACIRCLE_TEST_BASE=live DATACIRCLE_TEST_OUT="$OUT" "$VIM" -Nu tests/vimrc -i NONE -n -es -S tests/run.vim < /dev/null
CODE=$?
cat "$OUT"
exit $CODE
