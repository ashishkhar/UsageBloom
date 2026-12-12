#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build ../media ../site/media
swiftc -O -o build/film video/*.swift ../Sources/{Art,MenuMeters,Usage}.swift -framework AppKit
swiftc -O -o build/score score/main.swift
