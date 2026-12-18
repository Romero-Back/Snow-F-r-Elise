#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
build="$(mktemp -d "${TMPDIR:-/tmp}/snow-core.XXXXXX")"
trap 'rm -rf "$build"' EXIT
swiftc -module-cache-path "$build/modules" \
  Sources/FurElise/{SelectionRequestState,SceneArrangement,DesktopGeometry,RenderCache,DecorLibrary}.swift \
  Tests/main.swift -o "$build/tests"
"$build/tests"
