# Development and releases

## In development

[Ayo Osonowo (@ayooo1)](https://github.com/ayooo1) contributed the
[compatibility report](https://github.com/rewinddv/rewindDV/pull/10).
In Diagnostics, expand **Compatibility test report** to review the Markdown.
Choose **Copy Sanitized Report** to copy the preview. Check the report for
private details, fill in what you know and confirm the privacy checkbox
yourself before sharing. The app does not submit a report.

This feature is in the development source. The signed Beta 0.1.28 download
predates it.

## Beta 0.1.27 — App217 / Driver207

Check slow-forward support without starting tape movement. An attended trial
requires separate confirmation. Compare compressed DV and encoded audio,
review candidate changes, and export a separate derivative with a record of
each decision. Tape Evidence Maps also open faster on the synthetic benchmark.
See the [operator guide](Foundation/Docs/VariableSpeedRecovery.md). No physical
deck or recovery advantage has been qualified.

## Beta 0.1.26 — App216 / Driver206

Thanks to [Ayo Osonowo (@ayooo1)](https://github.com/ayooo1) for diagnosing
the Sony DCR-VX2000 STOP failure and contributing the disconnect fix and
two regression tests in [PR #5](https://github.com/rewinddv/rewindDV/pull/5).

Driver206 can now remove its own point-to-point connection when a camera
also asserts broadcast. It preserves the camera's broadcast flag and holds
the FireWire channel and bandwidth until a read confirms the flag cleared
on the same plug. A bus reset invalidates the old reservation. The change
is limited to a matching managed output connection.

If the broadcast persists beyond the app's 30-second cleanup deadline, the
app still locks the session and treats the capture as incomplete. Keep the
original capture folder. See [interrupted DV recovery](README.md#recover-an-interrupted-dv-capture).

The [signed and notarized download](https://github.com/rewinddv/rewindDV/releases/tag/beta-0.1.26)
includes the app, Driver206 and CLI. Follow the [installation guide](INSTALL.md)
and confirm that Diagnostics reports Driver B206. Simulations covered a second
capture. Physical VX2000 verification is still pending.

## Beta 0.1.25 — App215 / retained Driver205

The [engineering prerelease](https://github.com/rewinddv/rewindDV/releases/tag/beta-0.1.25)
includes the signed and notarized app, embedded extension and CLI. The package
passed verification after download. App215 and Driver205 have no physical
capture qualification. Earlier observations apply to the named builds only.

When receive cleanup fails, the monitor shows the STOP warning before waiting
for accepted writes. If the journal remains writable, rewindDV records how much
data reached disk. Hardware controls stay locked. The capture remains incomplete.
The app retains the signed Driver205 from [0.1.24 source](https://github.com/rewinddv/rewindDV/tree/a301fcc63a76e98689c7d33e4baf11a09f47c36a).
See [interrupted DV recovery](README.md#recover-an-interrupted-dv-capture).

## Beta 0.1.24 development source — App214 / Driver205

This source snapshot reduces memory use during metadata summaries and avoids
repeated frame analysis, packet formatting and segment searches. Live monitoring
withholds PCM when an audio section is marked untransmitted. Raw media remains
unchanged.

DV export now checks interrupted publication against the recorded evidence and
refuses to mark mixed DV/HDV input complete as DV alone. Driver changes cover
receive cancellation, reset generation, response handling and interrupt logging.

App214 was superseded before a downloadable package was published.
Physical capture and hardware compatibility remain unqualified for Driver205.

## Beta 0.1.23 — App213 / Driver204

This release includes the completed-capture CLI admission correction and recovery for queued FireWire Control Protocol replies when interrupt delivery stalls. The normal STOP, finalization and readiness paths retain their recovery instrumentation.

On the tested Sony MiniDV setup, two short PLAY/STOP monitor cycles, a 15-second GUI capture and a second short CLI-initiated capture finalized; both saved files opened in playback. The bounded session recorded 19 watchdog receive recoveries, one routed command-reply recovery and two startup bus resets. Each capture reported two CIP discontinuities and one incomplete frame. The known dropped-packet counter reported zero, which does not establish continuity. No post-STOP lockout, command timeout or reset storm was observed in this session. Driver start was delayed by about two minutes after boot; its cause is unknown. Capture continuity, long-duration endurance, broad deck/controller compatibility, HDV, live unload and surprise removal remain unqualified.

The exact signed App213 and Driver204 binaries are retained unchanged from the bounded qualified candidate, with implementation correspondence to the reviewed public source. The normal CLI is built from that reviewed public source.

The release is Apple silicon only and requires macOS 26 Tahoe or macOS 27 Golden Gate. Intel Macs and older macOS versions are unsupported; later macOS versions are not currently supported or qualified. The complete package is Developer ID signed and notarized. Original recordings were not modified.

## Beta 0.1.22 — App212 / retained Driver203

This release completes the camera and supplemental metadata decoder, human-readable field names and searchable inspector browser in Capture and Playback. Inspector tabs, filters and searches survive resizing; the file chooser supports repeated cancel and reopen. The accepted capture, recovery, archive and playback implementation is included. Reserved, absent, manufacturer-specific and disputed values remain explicit; catalog coverage is not a claim of complete IEC certification. See [recorded metadata](Foundation/Docs/RecordedMetadata.md) and [decoding limits](Foundation/Docs/MetadataDecodingLimits.md).

App212 retains the exact signed public-source Driver203, original driver version 0.1.11, without compiling or re-signing it. The host and normal 66-tool CLI are rebuilt from the reviewed public source. Offline validation and historical physical capture results remain separately scoped.

## Beta 0.1.13 — App203 / retained Driver203

This host-only update fixes two inspector and file-opening issues: Capture and Playback now keep the selected inspector view and metadata search while the window is resized, and the recorded-DV file chooser can be cancelled and reopened reliably. Capture and playback inspector state remain independent. No driver source or binary changed; App203 retains the exact signed public Driver203 (original driver version 0.1.11) byte for byte.

This is a software/UI update only. It does not add physical capture qualification. PAL and whole-tape results remain tied to the earlier builds listed in [COMPATIBILITY.md](COMPATIBILITY.md#successful-pal-and-whole-tape-captures).

<!-- project-status:start -->
**Current development:** rewindDV 0.1.28 (Beta). App build 218; driver build 207. [Reviewed public source](https://github.com/rewinddv/rewindDV/tree/426092e773c8f11a5e9290f812dc25bc5cb7bcfb).

**Latest public download:** [Beta 0.1.28 / Driver B207](https://github.com/rewinddv/rewindDV/releases/tag/beta-0.1.28) — engineering prerelease, Developer ID-signed and notarized. App build 218 retains Driver B207 (driver version 0.1.27) unchanged. Use normal macOS approval; no SIP change is required. Offline playback, Surgery and inspection require no driver activation. See the [hardware test limits](COMPATIBILITY.md) for this build.

Development source and downloads have separate identities and qualification. Application versions and driver builds advance independently. [Machine-readable status](PROJECT-STATUS.json).
<!-- project-status:end -->

## Beta 0.1.12 — App202 / retained Driver203

This Beta integrates accepted app lockout/reconnection fixes, capture startup/tail classification, preserved-source viewing ranges, held-timecode and metadata inspection improvements, bounded evidence retention, the restored cassette icon, preferred 16:9 initial window and Beta naming. All accepted runtime work is included in reviewed public source.

Driver203 removes private lineage metadata from the public binary without changing capture/recovery algorithms. App202 reuses that exact signed public-source driver; its original driver short version remains 0.1.11. Future app-only builds have an explicit source-contract and full-bundle reuse gate.

Successful PAL capture and whole-tape NTSC capture are documented with measured results and actual earlier builds in [COMPATIBILITY.md](COMPATIBILITY.md#successful-pal-and-whole-tape-captures). These historical results are separate from physical qualification of Driver203. Exact source, signing, notarization and ZIP identities are in release provenance.

## Alpha 0.0.96 full Developer ID prerelease

This published engineering prerelease integrates the accepted metadata/archive/receive
lineage and M1 inspector layout correction, builds its matching embedded driver
from the tagged public source, and retains the normal 66-tool CLI. Manual profile
selection, notarization, staple and restored-package verification are recorded in
artifact provenance. The latest-download block above identifies the actual
published artifact and exact source.

The M1 preview correction avoids eagerly laying out offscreen inspector rows.
Prior paced offline workspace retests passed; a new physical live-preview test
has not been performed. Prior SIP-on M1 capture used App188/Driver192, and the
App189 offline retest used different bytes. Neither qualifies this new package.

## Current cumulative engineering source

The cumulative source includes the integrated IEC pack classifier, interpretation provenance and epoch-aware mixed NTSC/PAL archive model. Software inventory covers all 256 pack IDs and 274 layout variants, including reserved, unassigned and opaque cases; this is not complete semantic support or IEC certification. Raw pack bytes, conflicting observations and unknown regions remain preserved. VAUX 0x61 fixed-bit interpretation remains unresolved.

Source-bound epochs carry physical ordinals, byte extents and rational cadence through acquisition maps, metadata reports, review ranges and filmstrip/contact-sheet consumers. Lossless reviewed-range exports split at recording-system boundaries and preserve ordered source bytes. Mixed-system single-file merge and film/container output reject with a segmented-export alternative. HDV uses a separate representation and gains no physical qualification from DV archive tests.

The source retains receive ownership/lifecycle and storage safeguards, the manual Developer ID archive pipeline, and the M1 preview inspector layout correction. Source tests and native offline archive/playback checks have separate receipts from final artifact verification. Physical PAL/HDV capture, full-tape endurance, broader device compatibility and the new package’s app-driver negotiation remain unqualified. The release provenance identifies the exact public-source build; earlier M1 observations do not qualify a rebuilt driver.


## Historical Alpha 0.0.93 / Driver B190 public download

Saved-DV opening presents the first frame without a whole-file index. Rapid
scrubbing prioritizes the latest request, and detailed metadata follows the
selected frame after gesture release. Exact coordinates and full-file forensic
assessment remain explicit scans; preview duration and ordinals are estimates.
Mixed-format seek metadata association remains an unresolved limitation.

A native `rewinddv` CLI also serves 66 MCP tools over stdio, using the running
app's same-user local socket and existing operation guards. Playback, Surgery,
archive inspection, evidence maps, review, multi-pass comparison and recovery-plan
preparation are available without the driver. External paths require a GUI
sandbox grant for the current session. Driver activation and physical supervised
recovery remain attended. See [CLI/MCP](Foundation/CLIAndMCP.md).

The Alpha 0.0.93 source passed offline package tests, native app/CLI builds and
read-only CLI/MCP/socket checks. These changes do not add physical capture
qualification. That historical downloadable
package was Alpha 0.0.93 / Driver B190, including the native arm64 CLI/MCP client.
The app, driver and CLI are ad-hoc signed with hardened runtime and are not
notarized. Driver activation is unnecessary for offline playback and Surgery.
The exact public package has not been installed or physically qualified.

ZIP SHA-256: `1d72e36932700230d2be98e66dc8718e514761576a9e2c6ae867861cdbff23e8`.

## Retained Alpha 0.0.89 / Driver B190 source changes

The retained Alpha 0.0.89 source hardened DMA retirement and transaction identity, device-generation
lifetimes, dispatch and callback ownership, user-client runtime binding, and
native cancellation completion lifetimes. Failed or unproved retirement retains
ownership and blocks reuse. The application requires the exact independent driver
build; app188 and driver190 are not coupled counters. The source also includes
lossless reviewed Surgery assembly and bounded archive/export cancellation.

Software validation and bounded NTSC capture/STOP/re-entry evidence are recorded
in [TEST-REPORT](TEST-REPORT.md) and [COMPATIBILITY](COMPATIBILITY.md). Shared driver
services remain loaded after normal capture STOP. Live extension unload remains
unqualified; [UNINSTALL](UNINSTALL.md) uses a shutdown/restart boundary.

A public ad-hoc package is prepared separately from the tested development-signed
installation. Check the explicit latest-download status above for the artifact
actually published. No normal SIP-on, notarized, broad hardware or full-tape claim
is made. Earlier release identities remain unchanged.

## Historical Alpha 0.0.87 / B188 source changes

The Alpha 0.0.87 / B188 source adds DMA-safe handling of unaligned partial receive
completions, bounded reset-segment recovery and capture shutdown supervision,
FCP response submission before command progression, retention of reset-ingress
Self-ID evidence, cancellation of obsolete reset recovery, and nonblocking reset
processing. Control-timer setup now precedes controller dependency copying; the
app also offers a direct route to macOS driver approval settings.

The FCP and reset-ingress improvements derive from the reviewed ASFireWire
behavior, with downstream preservation and ownership constraints retained.
Original received bytes, gap accounting and unknown continuity remain authoritative;
recovery does not claim to reconstruct missing packets. License and modification
notices remain attached to the imported components.

Software validation covers the package suite, native Release compilation, receive
lifecycle/ownership, FCP ordering and OHCI host regressions. See
[bounded physical evidence](COMPATIBILITY.md) and [known limitations](KNOWN-LIMITATIONS.md).
There is no new public binary: the development-signed candidate is not an approved
public distribution artifact. Full-tape endurance and the disappearance cause remain
open. Intermediate development versions are not manufactured into releases.

---

# Alpha 0.0.81 · Driver B183 — engineering alpha

Ad-hoc signed and not notarized. Installation requires disabling System Integrity
Protection (SIP), which reduces macOS security. Intended for experienced users
and dedicated test systems. Developer ID signing, notarization and normal SIP-on
distribution remain future work.

## Changes since Alpha 0.0.77

- DV/HDV post-capture reconstruction and verification now bound temporary-object
  lifetimes during long recordings. Independent rereads, hashes, retained source
  evidence and exclusive publication checks remain intact. This is not a claim
  about total app RAM or a promise of zero system swap.
- Saved raw DV playback handles NTSC, PAL and transitions between them in one
  file. Seeking, stepping, duration and source-frame numbering use validated DV
  frame boundaries and each system's exact stored cadence. Native video decoding
  and frame-based PCM follow those boundaries; source timecode is not used to
  invent missing frames.
- Playback inspector format, dimensions, cadence, chroma, audio and recording
  metadata share one identified source-frame snapshot. Playing metadata is
  sampled twice per second; system changes clear stale values and pausing resolves
  the selected frame. Missing or conflicting metadata stays unavailable.
- Whole-file size and duration remain separate from sampled source properties.
  The playback viewport and controls keep a fixed layout across format changes.
- Read-only DV source auditing also drains per-frame temporary objects.

The retained Build183 driver is unchanged. These application changes have offline
validation; they do not extend physical PAL, HDV, device or endurance qualification.
The public binary uses the exact retained ad-hoc Build183 extension.

## Known limits

The cancelled receive-task Stop path can suppress intermediate reconstruction or
verification progress while processing continues; the final result still arrives.
Saved raw DV playback rejects incomplete or unordered frame boundaries rather
than guessing past damaged structure. HDV playback is not qualified by this work.
Existing capture, hardware, recovery and security limitations remain documented
in this repository. Original captures are never rewritten by playback.

Alpha 0.0.78–0.0.80 were intermediate development builds, not public releases.
Alpha 0.0.77 remains historical and is superseded by this engineering release.
B178 remains withdrawn.

Source: https://github.com/rewinddv/rewindDV
Downloads and installation: https://github.com/rewinddv/rewindDV
Contact: info@rewinddv.com

## Download verification and offline validation

Download the ZIP and checksum from [Alpha 0.0.81](https://github.com/rewinddv/rewindDV/releases/tag/alpha-0.0.81).
Read [installation](INSTALL.md) and [removal/security restoration](UNINSTALL.md).

ZIP SHA-256: `3da2b307e481548be3a51c2fcf9ff3cfcee892a85b8ae4b66ea1620622aaedae`.

Validation passed: 438 Swift Testing tests, 14 XCTest tests, Debug and Release
builds, a fresh Release build from the pinned public source, bounded-memory and
repeated-job regressions, mixed NTSC/PAL playback, storage, manual stop,
admission/boundary, whole-tape/recovery orchestration and quit supervision.
The candidate passed archive, signature, architecture, driver-identity and
personal-information checks. These are offline checks; the packaged ad-hoc app
has not been installed or newly physically qualified.

---

# Alpha 0.0.77 / Driver Build183 — historical, superseded

Engineering alpha. Ad-hoc signed and not notarized.
Installation requires disabling System Integrity Protection (SIP),
which reduces macOS security.

Alpha 0.0.77 / Driver Build183 is intended for experienced users and dedicated/test systems.

- Canonical source: https://github.com/rewinddv/rewindDV
- [Installation and checksum verification](https://github.com/rewinddv/rewindDV/blob/alpha-0.0.77/INSTALL.md)
- [Uninstall, rollback and restore security](https://github.com/rewinddv/rewindDV/blob/alpha-0.0.77/UNINSTALL.md)
- [Sanitized issue reports](https://github.com/rewinddv/rewindDV/issues)

Download **rewindDV-Alpha-0.0.77-Build183-AdHoc.zip** and its `.sha256` sidecar.
This historical tag's automatic source archives contain the former hub snapshot, not the application's source. See [release provenance](RELEASING.md).

```sh
shasum -a 256 -c rewindDV-Alpha-0.0.77-Build183-AdHoc.zip.sha256
```

ZIP SHA-256: `5b8e2787f3b48485fb54392a40fca3c5ea688ef944dbc61ba7c38f72dff31d77`.

The package contains the app and reviewed installation/removal documents. The app and DriverKit extension are ad-hoc signed; no development provisioning profile is included. No local re-signing or developer-account registration is required.

Offline validation passed: 427 Swift Testing tests, 14 XCTest tests, admission, boundary, manual-stop-tail, whole-tape/recovery orchestration, PLAY callback and quit-supervision regressions, Release build and strict signature/bundle checks. The exact archive passed the personal-information audit.

Existing bounded runtime evidence covers Apple silicon, macOS 27.0.1, recorded NTSC DV and a Sony HVR-M15U. This repackaged ad-hoc artifact has not been installed or newly physically qualified. Fresh-system installation, broader macOS/deck/adapter compatibility, PAL/HDV capture, full-length endurance, natural end-of-tape and active-capture disconnect/power loss remain unverified. The supported controller match is PCI 11c1:5901. Unknown continuity and unresolved content-quality markers remain unknown; saved-byte hashes do not establish flawless audiovisual content.

Normal Developer-ID-signed, notarized, SIP-on distribution remains future work dependent on Apple distribution prerequisites. No Apple endorsement is implied.

Alpha 0.0.63 / Driver B178 remains withdrawn. Do not post support ZIPs, raw logs, personal paths, device identities or footage in public issues. Project contact: info@rewinddv.com.

## Previous release

Alpha 0.0.63 / Driver B178 is an older development build and has been withdrawn from distribution.

---

## Historical Alpha 0.0.77 source release

# Alpha 0.0.77 source release notes

Application source: `02ebc9eec11448c951fbacdd62b179f28a920f45`.
Retained driver source: `67c5e03f8fd6387a34322d373523f32cf53dc2a5`, Build183.
The export's unsigned build is distinct from the unchanged qualified binaries.

The capture-start correction reserves foreground ownership before joining an
existing device query. It prevents background observation from overtaking that
reservation, rechecks cancellation and route, and submits receive once. The
receiver startup allowance begins after the query join. A rejected submission
does not clean up another session or borrow its final counters. Cancellation and
rejection wording avoid false saved-media and new STOP-obligation claims;
existing STOP uncertainty is preserved until appropriate proof resolves it.

The 2026-10-02 targeted retest passed the first-attempt manual, cancellation,
follow-up and idle-reconnect scenarios. Saved files finalized and representative
playback showed no operator-noticed audiovisual issue. Physical query overlap
and waiting cancellation were not exercised. The historical rejection owner and
marked-frame causes remain unresolved. Details and quality caveats are in
[COMPATIBILITY](COMPATIBILITY.md) and [KNOWN-LIMITATIONS](KNOWN-LIMITATIONS.md).

This snapshot retains the preceding address representation, interrupt formatter,
rational clock and metadata implementation work with required Apache/BSD/MIT
notices. The admission delta adds no third-party dependency or effective license
change. No original capture or historical qualification result is rewritten.

The source package keeps reviewed synthetic fixtures, portable signing
configuration and a generic icon. It contains no private Git history, signed
application, development profile or original recording. An initial public import
will be a new source snapshot, not the private development branches or tags.

## Historical Alpha 0.0.94 offline distribution

The preserved Alpha0.0.94 download uses reduced app entitlements and includes no DriverKit extension. Driver discovery/activation, deck control and physical acquisition are disabled by an explicit bundle distribution flag. That historical package excludes the driver. Current full distribution instructions are in INSTALL.md. Playback, metadata inspection, supported archive/export and CLI/MCP remain available without a SIP change. Read [offline distribution instructions](Foundation/OFFLINE-DISTRIBUTION.md). An earlier full ad-hoc candidate was rejected on a SIP-enabled host because of restricted DriverKit app entitlements; it was not published.
