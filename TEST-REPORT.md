# Beta 0.1.27 offline validation

The reviewed source passed 614 Swift Testing and 14 XCTest cases. Synthetic
tests covered NTSC and PAL, repeated and conflicting pictures, encoded audio
and independent verification of derivative bytes. The 4,097-record benchmark
opened a verified tape map in about 148 ms versus 299 ms previously on the
test Mac. The comparison used a warm file cache and all 17 pages matched.

The public ZIP matched its published hash. Its extracted files matched the
reviewed manifest. Developer ID, profile and ticket checks passed for the
app and its driver. The signed CLI advertised 78 MCP tools.

No physical playback, capture or recovery improvement has been established.
Hardware tests and mixed installed driver combinations remain pending.

# Beta 0.1.26 software and distribution validation

The offline VX2000 regression reproduces the register transition reported by
[@ayooo1](https://github.com/ayooo1). It confirms the exact compare and swap,
retention of the channel and bandwidth while broadcast persists, and release
after a matching clear observation. A second simulated session reached Active
and stopped. Additional cases cover input plugs, mismatched leases, lost
responses, reset ordering, owner close and a changed resource manager.
The package passed 597 Swift Testing cases and 14 XCTest cases.

The freshly signed app, Driver206 and CLI matched the Apple notarization
tickets after extraction from the public download. The app passed Gatekeeper
and distribution assessment. All four GitHub assets matched the reviewed
candidate. The software checks included 15 CMP cases and receive lifecycle
tests with AddressSanitizer and UndefinedBehaviorSanitizer.

A physical VX2000 test still needs to establish the order of tape STOP and
capture STOP, when broadcast clears and whether a second capture can finish
without a restart. Driver activation and physical capture remain unverified.
Share a sanitized summary only.

# Beta 0.1.25 software validation

App215 retains signed Driver205 from the Beta 0.1.24 source. The package suite passed
597 Swift Testing cases and 14 XCTest cases. The release and status tools passed
76 tests. Host-side storage, admission and manual STOP regressions passed.

Synthetic PAL and NTSC recordings with two frames recovered both frames byte
for byte after a delayed write. A simulated failure to synchronize the second
write recovered only the first frame and excluded the remaining record bytes.
An isolated SwiftUI monitor fixture rendered the physical STOP warning while
checkpointing was still in progress, then showed the recovery instructions.
The downloaded signed package passed signature, profile, notarization ticket,
Gatekeeper and distribution checks. The full installed-app UI remains untested.
These tests do not qualify actual FireWire cleanup, device activation, capture
continuity or physical compatibility.

# Historical Beta 0.1.12 validation

Reviewed public source passes 562 Swift Testing cases (127 control, 98 monitor, 337 archive) and 14 XCTest cases. Release tooling passes 44 regressions, status tooling 14, signed-distribution tooling 13, identity tooling 12 and retained-driver tooling three. These are software tests, separate from physical acquisition.

The native public-source Driver203 archive passed Developer ID signature, profile, architecture and PCI authorization checks. Final App202 host-only compilation passed and copied signed Driver203 without rebuilding or re-signing it. Its full bundle manifest matched before and after copy and outer-app signing. Driver203 retains its original 0.1.11 short version while App202 is 0.1.12. Failed preliminary project-path attempts were retained locally and produced no delivered candidate.

Published release provenance records final hashes, accepted notarization and native distribution assessments. This publication pass performs no new physical deck operation. [Compatibility](COMPATIBILITY.md) records successful earlier PAL captures and a completed whole-tape NTSC job, plus later bounded reconnect/capture/reread and idle-stability observations.

# Historical Alpha 0.0.93 public validation

Alpha 0.0.93 / app188 / Driver B190 public source passes 273 Swift Testing
cases, 14 XCTest cases, native app/driver/CLI Release builds, 38 release-tool
regressions, 10 status tests and 10 disclosure tests. The restored public ZIP
passes exact manifest/hash/mode checks, strict ad-hoc signature verification
and architecture checks. The packaged client responds to read-only app status
and enumerates all 66 MCP tools.

Automated disclosure findings were retained and manually reviewed: a
nonsemantic binary-byte collision, generic documented volume examples and
structured signature resources. The reviewed package contains no personal
signing identity or provisioning profiles. No fresh physical qualification or
installation of this exact package was performed.

## Retained Alpha 0.0.89 validation

Alpha 0.0.89 / app188 / Driver B190 has completed source-bound offline validation:
464 Swift Testing cases, 14 XCTest cases, 26 host/integration gates, 22 native
playback runs, Debug/Release builds, and focused DMA, callback, transaction-identity
and sanitizer regressions. These are software results for accepted development.
Fresh public source and distribution-build checks are recorded with the public
package provenance; they do not extend hardware qualification.

Five bounded NTSC DV captures on one Sony HVR-M15U setup passed normal capture
STOP/retirement and re-entry while the driver stayed loaded. The longest saved
DV was 238.038 seconds. See [COMPATIBILITY](COMPATIBILITY.md) for actual durations
and retained continuity observations. Live global unload remains unqualified.
The public ad-hoc package is not newly installed or physically qualified.

## Retained earlier test report

# rewindDV alpha test report

- Application version (About rewindDV):
- Driver build (separate from application version):
- Canonical release tag/URL or full public source commit:
- Physical hardware test or synthetic/offline test:
- Mac model / Apple chip / macOS version:
- FireWire adapter chain, controller topology and cables (no unique IDs):
- Deck/camcorder manufacturer and exact model / firmware if known:
- Deck remote/output settings; DV vs HDV:
- Recorded format (DV / DVCAM / Digital8 / HDV):
- System mode: NTSC/PAL, SP/LP where applicable:
- Destination SSD / connection / filesystem / free space:
- Local date, time and time zone of test:
- Was optional system logging running?
- Steps performed, in order:
- Actual test duration / whole-tape or bounded test:
- Success/failure stage (connection, playback, capture, finalization, verification, export):
- Expected result:
- Actual result (picture/audio/timecode/meters/transport):
- PLAY/STOP repeated successfully?
- Manual capture result and reported loss counters:
- Whole-tape rewind, start, gaps, natural stop, verification, notification:
- Did exported clip play correctly?
- Was there a hang, crash, reboot or physical STOP intervention?
- Sanitized error/loss summary (no raw logs):
- Support ZIP retained locally? (Do not post it or its identifying filename.)
- Manifest omissions/warnings, if any:
- Additional comments:

- [ ] No private footage, raw logs, support archives, personal paths, serials/GUIDs or credentials are included in this public report.

Public reports contain sanitized summaries only. Request a private transfer
channel before sharing detailed evidence; follow [PRIVACY.md](PRIVACY.md).
A result applies only to the tested configuration and duration. Synthetic/offline
tests are not physical hardware qualification. A successful hash check is not
proof of flawless source tape.
