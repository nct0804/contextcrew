#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat Tests/ReturnTests.swift benchmarks/scripts/WorkflowReplay.swift > "$work/Replay.swift"
set --
for source in Sources/*.swift; do
    set -- "$@" "$source"
done
mkdir -p .build
swiftc -D TESTING -module-cache-path .build/modules "$@" "$work/Replay.swift" -o "$work/replay"
"${PYTHON:-python3}" benchmarks/scripts/workflows.py "$work/replay" "$work"
