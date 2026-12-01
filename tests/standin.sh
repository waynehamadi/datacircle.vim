#!/bin/bash
# The tests on a stand-in API: tests/standin.sh [vim]
cd "$(dirname "$0")/.." || exit 1
VIM=${1:-vim}
PORT=$(python3 -c "import socket; s = socket.socket(); s.bind(('127.0.0.1', 0)); print(s.getsockname()[1])")
LOG=$(mktemp)
OUT=$(mktemp)
python3 tests/standin.py "$PORT" "$LOG" &
PID=$!
trap 'kill $PID; rm -f "$LOG" "$OUT"' EXIT
for _ in $(seq 50); do curl -s "http://127.0.0.1:$PORT/v1/apis" > /dev/null && break; sleep 0.1; done
: > "$LOG"
DATACIRCLE_TEST_BASE="http://127.0.0.1:$PORT" DATACIRCLE_TEST_LOG="$LOG" DATACIRCLE_TEST_OUT="$OUT" \
  "$VIM" -Nu tests/vimrc -i NONE -n -es -S tests/run.vim < /dev/null
CODE=$?
cat "$OUT"
exit $CODE
