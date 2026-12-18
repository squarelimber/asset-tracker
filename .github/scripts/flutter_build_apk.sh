#!/usr/bin/env bash
# Runs `flutter build apk "$@"` with bounded backoff retries when Gradle hits
# transient upstream network or rate-limit errors (e.g. Maven Central HTTP 429).
# Real compilation or configuration failures exit immediately without retrying.
set -euo pipefail

max_attempts=3
attempt=1
log_file="$(mktemp)"
trap 'rm -f "$log_file"' EXIT

while true; do
  set +e
  flutter build apk "$@" 2>&1 | tee "$log_file"
  status=${PIPESTATUS[0]}
  set -e

  if [ "$status" -eq 0 ]; then
    exit 0
  fi

  if [ "$attempt" -ge "$max_attempts" ]; then
    exit "$status"
  fi

  if grep -Eiq 'status code (429|502|503|504)|Too Many Requests|Could not (GET|HEAD|download)|Connection reset|Read timed out|UnknownHostException' "$log_file"; then
    delay=$((attempt * 15))
    echo "::warning::Android build hit a transient network/rate-limit error (attempt ${attempt}/${max_attempts}); retrying in ${delay}s..."
    sleep "$delay"
    attempt=$((attempt + 1))
  else
    exit "$status"
  fi
done
