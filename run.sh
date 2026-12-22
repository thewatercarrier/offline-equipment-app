#!/usr/bin/env bash
# Usage: ./run.sh setup.json commands.jsonl > results.jsonl
DIR="$(cd "$(dirname "$0")" && pwd)"
if [ -x "$DIR/core/build/run" ]; then
  exec "$DIR/core/build/run" "$@"
fi
exec dart "$DIR/core/bin/run.dart" "$@"
