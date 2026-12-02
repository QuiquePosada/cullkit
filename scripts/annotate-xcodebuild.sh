#!/bin/bash
# Turns compiler diagnostics in an xcodebuild log into GitHub annotations, so build
# failures can be read from the check run without downloading logs.
# Usage: annotate-xcodebuild.sh <log file>
set -u
log="$1"
root="$(pwd)/"
grep -E '^/.+:[0-9]+:[0-9]+: (error|warning): ' "$log" | sort -u | while IFS= read -r line; do
  file="${line%%:*}"; rest="${line#*:}"
  lineno="${rest%%:*}"; rest="${rest#*:}"
  col="${rest%%:*}"; rest="${rest#*: }"
  level="${rest%%:*}"; message="${rest#*: }"
  echo "::${level} file=${file#"$root"},line=${lineno},col=${col}::${message}"
done
# Test failures: "<file>:<line>: error: <test> : <message>" (no column).
grep -E '^/.+:[0-9]+: error: ' "$log" | sort -u | while IFS= read -r line; do
  file="${line%%:*}"; rest="${line#*:}"
  lineno="${rest%%:*}"; message="${rest#*: error: }"
  echo "::error file=${file#"$root"},line=${lineno}::${message}"
done
# Diagnostics without a file position (linker, package resolution, signing).
grep -E '^(error|xcodebuild: error|ld: error): ' "$log" | sort -u | head -20 | while IFS= read -r line; do
  echo "::error::${line}"
done
exit 0
