#!/bin/bash
# Compiles the pure logic files together with the checks and runs them.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)/checks"
swiftc -o "$out" Sources/ClaudeUsageBar/History.swift Sources/ClaudeUsageBar/Support.swift Sources/ClaudeUsageBar/Inbox.swift Checks/main.swift
"$out"
