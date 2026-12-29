#!/bin/zsh
# Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
set -euo pipefail
# Offline extraction regression for startup busy, lockout, and confirmed state-5
# quarantine boundaries. Links no IOKit service or installed app bundle.
[[ $# == 1 && -d "$1" ]] || { print -u2 'Supply an existing task-local output directory'; exit 2; }
output=${1:A}
python3 - "$output" <<'PY'
import pathlib, sys
out = pathlib.Path(sys.argv[1])
bridge = pathlib.Path('Foundation/App/DriverBridge.swift').read_text()
app = pathlib.Path('Foundation/App/RewindDVApp.swift').read_text()
fixture = pathlib.Path('Foundation/Tools/StartupGuidanceRegression.swift').read_text()

err_start = bridge.index('enum ControlAttemptDisposition:')
err_end = bridge.index('\nprivate final class OpenDriverConnection')
bridge_types = bridge[err_start:err_end]

methods = []
for marker, end_marker in [
    ('  func releaseWholeTapeOwnership()', '\n  func wholeTapeStopObserved()'),
    ('  private static func driverAttachment(\n    for assessment:', '\n  func invalidateDriverAttachmentObservation()'),
    ('  private func automaticDeviceHandshake()', '\n  private func handshakeRouteStillCurrent('),
    ('  private func observeWindStop(', '\n  func chooseArchive()'),
]:
    a = app.index(marker)
    b = app.index(end_marker, a)
    methods.append(app[a:b])

fixture = fixture.replace('// PRODUCTION_DRIVER_BRIDGE_ERROR', bridge_types)
fixture = fixture.replace('  // PRODUCTION_MODEL_LOCKOUT_METHODS', '\n\n'.join(methods))
(out / 'StartupGuidanceFixture.swift').write_text(fixture)
PY
xcrun swiftc -swift-version 6 -parse-as-library -Onone \
  "$output/StartupGuidanceFixture.swift" \
  Foundation/App/{DriverReadiness,ControlWire,InspectorWire,CapabilityWire,WindStopObserver,AVCSpecificationCatalog}.swift \
  Foundation/Sources/RewindDVMonitorCore/*.swift \
  Foundation/Sources/RewindDVArchiveCore/*.swift \
  -o "$output/StartupGuidanceRegression"
"$output/StartupGuidanceRegression"
