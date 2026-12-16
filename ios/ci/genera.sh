#!/usr/bin/env bash
# Genera il progetto Xcode in CI. XcodeGen si scarica già compilato dalla sua pagina dei rilasci:
# con Homebrew servivano 7 minuti a ogni esecuzione, e una volta il passo è rimasto bloccato per 45.
set -euo pipefail
if ! command -v xcodegen >/dev/null 2>&1; then
  if curl -fsSL --retry 3 -o "$RUNNER_TEMP/xcodegen.zip" https://github.com/yonaskolb/XcodeGen/releases/latest/download/xcodegen.zip \
     && unzip -q -o "$RUNNER_TEMP/xcodegen.zip" -d "$RUNNER_TEMP"; then
    export PATH="$RUNNER_TEMP/xcodegen/bin:$PATH"
  else
    brew install xcodegen
  fi
fi
xcodegen --version
xcodegen generate
pod install
