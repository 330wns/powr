#!/bin/zsh
# Build the powr CLI → build/powr
set -e
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -O -o build/powr powrport/SMC.swift powrport/PowerReader.swift cli/main.swift
echo "built: $(pwd)/build/powr"
