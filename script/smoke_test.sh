#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
mkdir -p .build/ModuleCache
swiftc -parse-as-library -module-cache-path .build/ModuleCache \
  Sources/ScreenControl/Models/KeepAwakeOptions.swift Sources/ScreenControl/Models/Layouts.swift Sources/ScreenControl/Support/ArrangementGeometry.swift \
  Sources/ScreenControl/Support/ActionDecision.swift Sources/ScreenControl/Services/DisplayService.swift \
  Sources/ScreenControl/Support/AppIdentity.swift Sources/ScreenControl/Services/AccessibilityService.swift \
  Sources/ScreenControl/Models/ChromeWorkspace.swift Sources/ScreenControl/Services/ChromeService.swift \
  Sources/ScreenControl/Services/KeepAwakeService.swift Sources/ScreenControl/Services/WindowService.swift script/smoke_tests.swift -o .build/ScreenControlSmokeTests
.build/ScreenControlSmokeTests
node --test StreamDeck/plugin.test.js
