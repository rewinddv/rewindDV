# Local CLI and MCP control

`rewinddv` is a native command-line client for the running rewindDV LAB app. The
same executable also serves MCP over standard input/output. Commands use the
app's existing playback, preservation, capture and driver models; the app owns
all source files, capture state and deck connections. Start the app and accept
its testing notice before sending commands.

Build the client with the selected Xcode toolchain:

```sh
xcrun swift build \
  --package-path Foundation --product rewinddv
```

Run `Foundation/.build/debug/rewinddv status` or put the built executable on
`PATH`. Commands take `key=value` arguments and print one JSON object. Use an
absolute path for every file or directory argument. Quote arguments containing
spaces:

```sh
rewinddv playback.open "path=/absolute/example/Capture 001.dv"
rewinddv playback.seek seconds=12.5
rewinddv playback.metadata
rewinddv surgery.range first=100 end=125
rewinddv surgery.export "destination=/absolute/example/Derived"
```

Operations that scan or export return immediately. Poll the matching `.status`
command for completion, error, progress, and output path. A new export creates
a separate directory; the source is never overwritten. `rewinddv` without a
command lists the available commands. Omitting a command's required arguments
prints the required argument names.

For an MCP client, configure a local stdio server with command set to the
absolute path of the `rewinddv` executable and arguments set to `["mcp"]`.
The server implements MCP `2025-06-18` `initialize`, `ping`, `tools/list` and
`tools/call`. Each command appears as a tool named `rewinddv_...`, with dots
replaced by underscores. For example, `playback.metadata` is exposed as
`rewinddv_playback_metadata`. Tools return JSON in both text content and
`structuredContent`; rejected operations set `isError`.

The app listens on a mode-0600 Unix socket in its own temporary container and
checks that each peer has the same user ID. The MCP process writes protocol
messages only to stdout. It accepts no remote connections.

The app sandbox requires a user grant before it can open a new external file
or write to a new external folder. Choose that source or destination in the
app for the current session, then use its path in CLI/MCP commands. Grants may
need to be renewed after restarting the app. A path that the shell can read
is not automatically readable by the app. The app's own container paths are
available without a new grant. This is a current limit on unattended use of
previously ungranted paths; commands report it explicitly.

Playback, Surgery, archive verification, evidence maps, scene review, review
queues, multi-pass comparison, forensic prefix export, and recovery-plan
preparation work without the DriverKit extension. Deck and capture commands
require the matching driver, a selected operational deck, and the app's normal
operation guards. `driver.activate` only presents the app's confirmation;
macOS approval remains interactive. Recovery-plan commands never move tape.
Physical supervised recovery passes remain an attended GUI operation with
physical-tape and STOP confirmations. Do not use generic deck/capture tools as
a substitute for that supervised recovery workflow.

## Variable-speed comparison and supervised tests

See [Variable-speed DV recovery](Docs/VariableSpeedRecovery.md) before operating a deck. Use the full app and its matching driver for any device access. All arguments are strings. Use absolute paths with an existing sandbox grant. Start a comparison with both original files. A successful start returns an opaque UUID in `id`. Poll until `busy` is false and `completed` is true, then inspect each eligible candidate.

```sh
rewinddv speed.compare reference="$NORMAL_DV" received="$REREAD_DV" context=dvSP
rewinddv speed.status
rewinddv speed.status run=0 candidate=0
rewinddv speed.summary
rewinddv speed.choose id="$REVIEW_ID" frame="$FRAME" choice=video
rewinddv speed.export id="$REVIEW_ID" kind=comparison destination="$NEW_REPORT_DIRECTORY"
rewinddv speed.status
rewinddv speed.export id="$REVIEW_ID" kind=derivative destination="$NEW_MEDIA_DIRECTORY"
rewinddv speed.status
```

Use only the offered `video`, `audio`, `whole` choices or `original`. A frame is a zero-based reference ordinal. A candidate index addresses the report list. Every eligible frame needs a decision for media export and at least one decision must select a donor. An evidence-only export needs no decisions. Each export needs a fresh folder name. To request cancellation during comparison or publication, run `rewinddv speed.cancel id="$REVIEW_ID"`. Keep any incomplete output isolated. A final marker is authoritative.

The following are separate operations, never a batch. Use the selected deck's decimal GUID. Read its device information in the app first. A profile lookup is local and works offline. Inquiries require permission for the selected idle device.

```sh
rewinddv slow.profile guid="$GUID"
rewinddv slow.inquire guid="$GUID" stopped=true
rewinddv slow.status
```

Use `rewinddv slow.cancel id="$INQUIRY_ID"` to revoke the current inquiry after its outstanding request. For an independently authorized, attended motion test, choose just one available two-digit hexadecimal mode from `slow.status`. Confirm physical STOP access and write protection before setting the intent below. The destination here is an existing writable parent. A successful start returns the trial UUID. Keep the app's red Stop button accessible.

```sh
rewinddv slow.characterize guid="$GUID" mode="$MODE" seconds=15 context=dvSP destination="$PARENT" intent=attended-stopped-write-protected-native-dv
rewinddv slow.status
```

For early STOP use `rewinddv slow.stop id="$TRIAL_ID"`. A request acknowledges intent only. Wait for mechanical confirmation and saved-data verification. If instructed, stop the deck physically and confirm in the app. No CLI call can assert a physical stop on your behalf. Approving a targeted recovery plan remains an attended GUI operation. `recovery.status` includes the requested mode and outcome for each attempt.

### JSON contract

| Schema | Fields and interpretation |
| --- | --- |
| `rewinddv.slow.v1` | Local `inquiry` text and seven `rows` with `mode` 31–37, `detail`, `available` boolean. Optional `inquiryID`, `trialID`, `active`, `status`, `outcome`. |
| `rewinddv.slow-profile.v1` | `historicalOnly` is true. `inquiry` in operand order and local `trials` including `mode`, numeric `operand`, `context`, `system`, observation date and outcome. Optional numeric reported operand, output count, fps and ratio. |
| `rewinddv.speed-status.v1` | Local `id`, `busy`, `completed` (comparison present), `message`, `exportState` (notRun, writing, verified or incomplete), optional run and candidate counts and requested detail. May contain local paths and hashes. |
| `rewinddv.speed-summary.v1` | Shareable aggregate counts and optional `deliveredFPS`, `timedRatio` and `reviewedChanges`. No paths, raw observations, media, device identities or tape labels. |
| `rewinddv.speed-review.v1` | Local comparison and completion sidecars detailed in the operator guide. |

Missing optional fields mean unavailable. Ignore additional fields under the same schema. Reject unknown major versions for decisions. Native contexts are `dvSP`, `dvLP` and `dvcam`. The additional comparison contexts `unknown`, `converted` and `hdv` cannot enable media substitution. Never infer a tape format from an extension.
