#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build film/build media site/media
swiftc -target "$(uname -m)-apple-macos13.0" -o build/previews scripts/preview/main.swift Sources/{Art,MenuMeters,Panel,Usage}.swift
build/previews
