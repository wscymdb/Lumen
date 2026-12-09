#!/bin/bash
set -euo pipefail
LUMEN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$LUMEN_ROOT"
mkdir -p .build/module-cache
swiftc -parse-as-library -swift-version 5 -module-cache-path .build/module-cache \
    Sources/Lumen/Models.swift Sources/Lumen/ProfileStore.swift Sources/Lumen/Overlay.swift \
    Checks/LumenChecks.swift -o .build/LumenChecks
.build/LumenChecks
