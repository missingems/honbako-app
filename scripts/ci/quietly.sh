#!/bin/bash
set -uo pipefail
log=$1; shift
"$@" > "$log" 2>&1 && exit 0
code=$?
grep -E 'error:|\*\* .* FAILED' "$log" | sort -u | tail -40 \
    | sed -E 's/Apple (Development|Distribution): [^"(]*(\([A-Z0-9]{10}\))?/a certificate/g; s/[A-Z0-9]{10}(\.|\)|"|'"'"'| |$)/…\1/g; s/[^ ]+@[^ ]+/…/g'
echo "::error::$1 failed ($code)"
exit "$code"
