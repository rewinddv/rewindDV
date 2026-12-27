#!/bin/zsh
# Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
set -euo pipefail
# Uses a dedicated offline entry point. Never launches the installed app.
[[ $# == 1 && -d "$1" ]] || { print -u2 'Supply an existing task-local output directory'; exit 2; }
output=${1:A}
xcrun clang -mmacosx-version-min=26.0 -c Foundation/App/LiveReceiveAtomics.c -o "$output/speed-atomics.o"
xcrun swiftc -swift-version 6 -parse-as-library -Onone -j 6 \
  -target arm64-apple-macos26.0 -D REWINDDV_OFFLINE_REGRESSION \
  -import-objc-header Foundation/App/LiveReceiveAtomics.h \
  Foundation/Tools/{SlowWorkspaceRegression,MultiPassUIRegression}.swift \
  Foundation/App/*.swift Foundation/Sources/RewindDVMonitorCore/*.swift \
  Foundation/Sources/RewindDVArchiveCore/*.swift "$output/speed-atomics.o" \
  -o "$output/SlowWorkspaceRegression"
"$output/SlowWorkspaceRegression" --ui-automation-no-driver
