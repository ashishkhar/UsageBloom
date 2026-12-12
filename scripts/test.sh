#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -target "$(uname -m)-apple-macos13.0" -warnings-as-errors -typecheck Sources/*.swift
swiftc -target "$(uname -m)-apple-macos13.0" -warnings-as-errors -o build/usage-tests Tests/main.swift Sources/{Usage,Art,MenuMeters,Panel}.swift
build/usage-tests
node --check site/app.js
node --test Tests/site.test.mjs
(cd site/download && shasum -a 256 -c SHA256SUMS.txt)
