// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
import AppKit
import SwiftUI

/// History is deliberately incapable of constructing TransportCapabilityReport.
/// A stored mode, a favorable model name and a past trial grant no permission.
struct SlowHistory: Codable {
  struct Trial: Codable {
    let guid: UInt64
    let context: String
    let mode: UInt32
    let date: Date
    let sample: DVSpeedAnalysis.Observation?
    let note: String
    var measurement: DVSpeedAnalysis.Measurement?
    var system: String?
  }
  struct Inventory: Codable {
    let guid: UInt64
    let observed: Date
    let support: [String]
  }
  var version = 1
  var inventories = [Inventory]()
  var trials = [Trial]()
  static let key = "rewinddv.slow.local.v1"
  static func load() -> Self {
    guard let data = UserDefaults.standard.data(forKey:key), data.count <= 1_048_576,
      let result = try? JSONDecoder().decode(Self.self,from:data), result.version == 1 else { return .init() }
    return result
  }
  mutating func record(_ report:TransportCapabilityReport) {
    inventories.removeAll { $0.guid == report.route.guid }
    inventories.append(.init(guid:report.route.guid,observed:report.observedAt,
      support:report.entries.map { $0.detail == "Not run" ? "Not run" : $0.support.title }))
  }
  mutating func save() {
    inventories = Array(inventories.suffix(64)); trials = Array(trials.suffix(128))
    if let data = try? JSONEncoder().encode(self), data.count <= 1_048_576 {
      UserDefaults.standard.set(data,forKey:Self.key)
    }
  }
  // Two independently timed, content-matched observations in the same
  // context may suggest a mode. Only fresh route proof can enable a command.
  func repeatable(_ trial:SlowTrial,system:String) -> Bool {
    let last = trials.filter { $0.guid == trial.route.guid && $0.mode == trial.command.rawValue &&
      $0.context == trial.context }.suffix(2)
    guard last.count == 2, last.allSatisfy({ $0.system == system }), let a = last.first?.measurement, let b = last.last?.measurement,
      let sha = a.referenceSHA256, sha == b.referenceSHA256,
      let left = a.referenceRange, let right = b.referenceRange, left.overlaps(right),
      a.sample.reported == b.sample.reported,
      a.sample.captureSHA256 != b.sample.captureSHA256, let x = a.referenceRatio, let y = b.referenceRatio,
      let u = a.uncertainty, let v = b.uncertainty, x > u, y > v, x+u < 1, y+v < 1 else { return false }
    return abs(x-y) <= u+v
  }

  func profile(_ guid:UInt64) -> [String:Any] {
    let rows = trials.filter { $0.guid == guid }.map { trial -> [String:Any] in
      var fields: [String:Any] = ["mode":String(format:"%02X",trial.mode),"operand":trial.mode,"context":trial.context,"outcome":trial.note,
        "observed":trial.date.ISO8601Format(),"system":trial.system ?? "unknown"]
      if let s = trial.sample { fields["reported"] = s.reported; fields["outputs"] = s.end-s.first }
      if let m = trial.measurement { fields["fps"] = m.deliveredFPS; fields["referenceRatio"] = m.referenceRatio }
      return fields
    }
    return ["schema":"rewinddv.slow-profile.v1","historicalOnly":true,"trials":rows,
      "inquiry":inventories.last(where:{ $0.guid == guid })?.support ?? []]
  }
}

@MainActor final class SpeedReviewModel: ObservableObject {
  typealias Analysis = DVSpeedAnalysis
  @Published private(set) var report: Analysis.Report?
  @Published private(set) var busy = false
  @Published private(set) var message = "Select two complete DV files. Every repeat stays in the original file."
  @Published private(set) var decisions = [Int:Analysis.Choice]()
  @Published private(set) var reference:URL?
  @Published private(set) var received:URL?
  @Published private(set) var id = UUID()
  @Published private(set) var receipt: Analysis.Receipt?
  @Published private(set) var exportState = "notRun"
  @Published var context = Analysis.Context.unknown {
    didSet {
      if context != oldValue { report = nil; decisions = [:]; receipt = nil; exportState = "notRun" }
    }
  }
  private var mapAcquisition: DVTapeEvidenceMapExporter.AcquisitionReportClassification?
  @Published private(set) var focus: Range<Int>?
  private var expectedHash: String?
  private var access = [URL]()
  private var worker: Task<Void,Never>?
  func set(_ url:URL, base:Bool, hash:String? = nil, range:Range<Int>? = nil,
    acquisition:DVTapeEvidenceMapExporter.AcquisitionReportClassification? = nil) {
    guard !busy else { return }
    context = .unknown
    if base { reference = url; expectedHash = hash; focus = range; mapAcquisition = acquisition } else { received = url }
    report = nil; decisions = [:]; receipt = nil; exportState = "notRun"
    let previous = access
    access = [reference,received].compactMap { $0 }.filter { $0.startAccessingSecurityScopedResource() }
    previous.forEach { $0.stopAccessingSecurityScopedResource() }
    message = "Compare the selected original files to start a new review."
  }
  func cancel() { worker?.cancel() }
  func compare(model:RewindDVModel) {
    guard !busy, let reference, let received else { return }
    busy = true; report = nil; decisions = [:]; receipt = nil; exportState = "notRun"; id = UUID()
    message = "Checking both originals and matching compressed pictures…"
    let mode = context, history = model.slowHistory.trials.filter { $0.context == mode.rawValue }.compactMap(\.sample)
    let expected = expectedHash, target = focus, bound = mapAcquisition
    let task = Task.detached(priority:.utility) {
      let result = try Analysis.compare(reference:reference,received:received,context:mode,history:history,target:target,mapAcquisition:bound)
      guard expected == nil || result.reference.snapshot.sourceSHA256 == expected else {
        throw Analysis.error("selected map or Surgery source changed")
      }
      return result
    }
    worker = Task {
      defer { worker = nil; busy = false }
      do {
        let value = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        try Task.checkCancellation()
        report = value
        if let measurement = value.measurement,
          let n = model.slowHistory.trials.lastIndex(where:{ $0.sample == measurement.sample }) {
          model.slowHistory.trials[n].measurement = measurement
          model.slowHistory.trials[n].system = value.received.snapshot.recordingEpochs.first?.system.rawValue
          model.slowHistory.save()
        }
        message = value.refusal ?? "\(value.candidates.count) suspect frames · \(value.reviewable.count) eligible for review. No original changed."
      } catch { message = "Comparison incomplete. " + error.localizedDescription }
    }
  }
  func choose(_ frame:Int,_ choice:Analysis.Choice) throws {
    guard !busy, let c = report?.candidates.first(where:{ $0.frame == frame }), c.eligible,
      choice == .original || c.choices.contains(choice) else { throw Analysis.error("choice unavailable") }
    decisions[frame] = choice; receipt = nil; exportState = "notRun"
  }
  func keepRemaining() {
    guard !busy, let report else { return }
    for c in report.reviewable where decisions[c.frame] == nil { decisions[c.frame] = .original }
  }
  func publish(_ destination:URL,media:Bool) throws {
    guard !busy, let report, let reference, let received, !media || canExport else {
      throw Analysis.error("complete the review before exporting a derivative")
    }
    busy = true; receipt = nil; exportState = "writing"; message = "Rechecking original evidence and writing a separate folder…"
    let choices = decisions
    let access = destination.deletingLastPathComponent().startAccessingSecurityScopedResource()
    let task = Task.detached(priority:.utility) {
      try Analysis.publish(report,reference:reference,received:received,destination:destination,decisions:media ? choices : nil)
    }
    worker = Task {
      defer {
        if access { destination.deletingLastPathComponent().stopAccessingSecurityScopedResource() }
        worker = nil; busy = false
      }
      do {
        receipt = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        exportState = "verified"
        message = "Verified and saved to \(destination.path)"
      } catch { exportState = "incomplete"; message = "Publication incomplete. " + error.localizedDescription }
    }
  }
  var canExport: Bool {
    guard let report, report.refusal == nil else { return false }
    return report.reviewable.count == decisions.count && decisions.values.contains(where:{ $0 != .original })
  }
  // Closed allowlist, deliberately separate from full-fidelity support logs.
  var redacted: [String:Any] {
    var fields:[String:Any] = ["schema":"rewinddv.speed-summary.v1","completed":report != nil]
    if let r = report {
      fields["compared"] = r.equal.compared; fields["pictureMatches"] = r.equal.picture
      fields["audioPayloadMatches"] = r.equal.audioPayload; fields["wholeMatches"] = r.equal.whole
      fields["audioDIFRepeats"] = r.received.repeatedAudioDIFs
      fields["audioPayloadRepeats"] = r.received.repeatedAudioPayloads
      fields["repeats"] = r.received.repeatedPictures; fields["audioSentinels"] = r.received.audioErrors
      fields["reviewable"] = r.reviewable.count; fields["reviewedChanges"] = receipt?.selectedFrames
      fields["timedRatio"] = r.measurement?.referenceRatio; fields["deliveredFPS"] = r.measurement?.deliveredFPS
    }
    return fields
  }
}

struct SlowInspector: View {
  @ObservedObject var model:RewindDVModel
  @ObservedObject var live:LiveMonitorModel
  @ObservedObject var job:WholeTapeCaptureModel
  let blocked:Bool
  @Binding var stopped:Bool
  @State private var context = DVSpeedAnalysis.Context.unknown
  @State private var seconds = 15
  @State private var attended = false
  var body: some View {
    ArchiveSection("Slow forward · experimental") {
      VStack(alignment:.leading,spacing:10) {
        Text("Check the selected deck while stopped. Seven specific inquiries only. This sends no PLAY and does not measure speed.")
        HStack {
          Button("Check slow-play support",systemImage:"magnifyingglass") {
            stopped = false; model.checkSlow()
          }.accessibilityIdentifier("slow-inquire")
            .disabled(blocked || !stopped || model.selectedRoute == nil || RewindDVRuntimeOptions.hardwareDisabled)
          if model.slowInquiryID != nil {
            Button("Cancel after current inquiry") { model.slowCancelled = true }
          }
        }
        if model.slowInventory?.singleTapeZero != true {
          Text("Use Read device information first. A single tape subunit 0 is required.").foregroundStyle(.orange)
        }
        Text(model.slowMessage).textSelection(.enabled)
        ForEach(DeckCommand.slowForwardModes) { c in
          let entry = model.slowReport?.entries.first { $0.command == c }
          HStack {
            Text(c.title).frame(width:160,alignment:.leading)
            Text(entry?.detail ?? model.previousSupport(c)).foregroundStyle(.secondary)
            Spacer()
            Button("Test \(c.title)") { start(c) }
              .accessibilityIdentifier("slow-test-\(c.rawValue)")
              .disabled(RewindDVRuntimeOptions.hardwareDisabled || blocked || !attended || !context.native ||
                model.slowReport?.permits(c,on:model.selectedRoute) != true)
          }
        }
        Divider()
        Text("One supervised test starts normal playback, requests one slow mode, then requests normal playback and STOP. Protective stops and uncertain results end the test. Stay by physical STOP. Save to a new location.")
        Picker("Confirmed native tape",selection:$context) {
          Text("Unconfirmed").tag(DVSpeedAnalysis.Context.unknown)
          ForEach(DVSpeedAnalysis.Context.allCases.filter(\.native),id:\.self) { Text($0.rawValue).tag($0) }
        }
        Stepper("Slow observation · \(seconds) seconds",value:$seconds,in:10...30)
        Toggle("I confirmed a stopped, write-protected native DV tape and can use physical STOP",isOn:$attended)
        if let guid = model.selectedDeckID {
          ArchiveDisclosure("Local history · never enables playback") {
            ForEach(model.slowHistory.trials.indices.reversed().filter { model.slowHistory.trials[$0].guid == guid },id:\.self) { n in
              let item = model.slowHistory.trials[n]
              Text("\(item.date.formatted()) · \(item.context) · \(DeckCommand(rawValue:item.mode)?.title ?? "Unknown mode") · \(item.note)")
              if let m = item.measurement { Text(speedLabel(m)) }
            }
          }
        }
      }.onChange(of:model.selectedRoute) { _,_ in attended = false }
    }
  }
  private func start(_ c:DeckCommand) {
    guard let route = model.selectedRoute, let trial = SlowTrial(c,route:route,seconds:seconds,context:context.rawValue) else { return }
    let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
    panel.message = "Choose a folder for this supervised \(c.title) capture. Selecting Start authorizes tape motion."
    panel.prompt = "Start test"
    guard panel.runModal() == .OK, let destination = panel.url, !blocked, !model.speedReview.busy, attended, model.permitsSlow(trial),
      !live.active, !live.busy, !model.navigationLocked, !RewindDVRuntimeOptions.hardwareDisabled else { return }
    attended = false; stopped = false
    job.start(model:model,live:live,destination:destination,trial:trial)
    if job.active { model.monitorSource = .deck; model.page = .capture }
  }
}

private func speedLabel(_ m:DVSpeedAnalysis.Measurement) -> String {
  let ratio = m.referenceRatio.map { String(format:"%.4f× ± %.4f× endpoint resolution",$0,m.uncertainty ?? 0) } ?? "Unknown"
  return String(format:"Reference advance %@ · %.2f output fps · %.1f%% repeats · %d matched outputs. %@",ratio,m.deliveredFPS,100*m.repeatFraction,m.matchedOutputs,m.explanation)
}

struct SpeedReviewView: View {
  @ObservedObject var review:SpeedReviewModel
  @ObservedObject var model:RewindDVModel
  @ObservedObject var map:TapeEvidenceMapModel
  @ObservedObject var surgery:SurgeryModel
  @State private var page = 0
  @State private var mapping = 0
  @State private var error = ""
  var body: some View {
    ArchiveSection("Multi-Pass · variable-speed comparison") {
      VStack(alignment:.leading,spacing:10) {
        Text("Compare original DV files, including repeated frames. A match does not prove independent reads or rule out concealment. Only a separate derivative can be exported.")
        Group {
          HStack {
            Button("Choose normal DV…") { choose(true) }
            Button("Use verified map") {
              if let url = map.verifiedDVURL { review.set(url,base:true,hash:map.receipt?.sourceSnapshot.sourceSHA256,acquisition:map.receipt?.acquisitionReport) }
            }.disabled(!map.canExportReports)
            Button("Use Surgery range") {
              if let url = surgery.sourceURL, let clip = surgery.clip {
                review.set(url,base:true,hash:clip.sha256,range:surgery.first..<surgery.end,
                  acquisition:map.receipt?.sourceSnapshot.sourceSHA256 == clip.sha256 ? map.receipt?.acquisitionReport : nil)
              }
            }.disabled(surgery.clip == nil || surgery.busy || surgery.hasUnappliedTimes || surgery.end <= surgery.first)
          }
          Text(review.reference?.lastPathComponent ?? "No normal reference")
          if let region = review.focus { Text("Surgery focus \(region.lowerBound)..<\(region.upperBound). Full files supply alignment anchors.") }
          HStack {
            Button("Choose reread DV…") { choose(false) }
            Text(review.received?.lastPathComponent ?? "No reread")
          }
          Picker("Operator-confirmed source",selection:$review.context) {
            ForEach(DVSpeedAnalysis.Context.allCases,id:\.self) { Text($0.rawValue).tag($0) }
          }
          Button("Compare original bytes",systemImage:"arrow.left.arrow.right") {
            page = 0; mapping = 0; error = ""; review.compare(model:model)
          }.disabled(review.reference == nil || review.received == nil)
            .accessibilityIdentifier("speed-compare")
            #if REWINDDV_OFFLINE_REGRESSION
            .offlineHitRegion("speed-compare")
            #endif
        }.disabled(review.busy)
        if review.busy { Button("Cancel comparison or export") { review.cancel() }.accessibilityIdentifier("speed-cancel") }
        Text(review.message).textSelection(.enabled)
        if !error.isEmpty { Text(error).foregroundStyle(.orange) }
        if let result = review.report { details(result).disabled(review.busy) }
      }.onChange(of:review.id) { _,_ in page = 0; mapping = 0 }
    }.accessibilityIdentifier("speed-review")
  }
  @ViewBuilder private func details(_ result:DVSpeedAnalysis.Report) -> some View {
    let equal = result.equal
    Text("\(equal.compared) mapped outputs · \(equal.whole) identical frames · \(equal.picture) picture matches · \(equal.audioPayload) equal audio payloads")
    Text("\(result.received.repeatedPictures) repeated pictures · \(result.received.audioErrors) encoded audio errors · \(result.received.unassessedAudioFrames) unassessed audio frames")
    Text("\(result.received.repeatedAudioPayloads) adjacent audio payload repeats · \(result.received.repeatedAudioDIFs) including headers and AAUX")
    if let m = result.measurement {
      Text(speedLabel(m))
      if let l = m.labels {
        Text("Timed outputs \(l.outputs) · timecode \(l.timecodes) · track positions \(l.trackPositions) · disagreements \(l.disagreements). Recorded labels only.")
      }
    }
    else { Text("Speed unknown. No unique matching timed trial for this context.") }
    if let a = result.audioWindow { Text("\(a.channels) channels · \(a.comparedTuples) encoded sample tuples · \(a.assessment)") }
    if let range = result.target {
      let mapped = result.mappedTargetFrames ?? 0
      Text("\(mapped) of \(range.count) selected source frames mapped. Only selected frames are eligible.")
    }
    if !result.timeline.isEmpty {
      Stepper("Picture run \(min(mapping+1,result.timeline.count)) of \(result.timeline.count)",value:$mapping,in:0...(result.timeline.count-1))
      let r = result.timeline[min(mapping,result.timeline.count-1)]
      Text("Received \(r.first)..<\(r.end) → reference \(r.source.map(String.init) ?? "unknown") · \(r.basis)")
    }
    if !result.candidates.isEmpty {
      Stepper("Suspect frame \(min(page+1,result.candidates.count)) of \(result.candidates.count)",value:$page,in:0...(result.candidates.count-1))
      let c = result.candidates[min(page,result.candidates.count-1)]
      Text("Reference \(c.frame) · donor \(c.donor.map(String.init) ?? "unknown") · \(c.reason)")
      if c.eligible {
        HStack {
          ForEach([DVSpeedAnalysis.Choice.original]+c.choices,id:\.self) { choice in
            Button(choice == .original ? "Keep original" : "Use donor \(choice.rawValue)") {
              do { try review.choose(c.frame,choice) } catch { self.error = error.localizedDescription }
            }.accessibilityIdentifier("speed-choice-" + choice.rawValue)
            #if REWINDDV_OFFLINE_REGRESSION
            .offlineHitRegion("speed-choice-" + choice.rawValue)
            #endif
          }
          Text(review.decisions[c.frame]?.rawValue ?? "Undecided")
        }
        if c.originalSHA256 != "", result.reference.snapshot == map.receipt?.sourceSnapshot {
          Button("Inspect in Tape Evidence Map") { map.jump(to:UInt64(c.frame)) }
        }
      }
    }
    HStack {
      Button("Keep remaining originals") { review.keepRemaining() }
      Button("Save comparison…") { publish(false) }
      Button("Export reviewed derivative…") { publish(true) }.disabled(!review.canExport)
      Button("Copy redacted summary") {
        guard let data = try? JSONSerialization.data(withJSONObject:review.redacted,options:[.prettyPrinted,.sortedKeys]) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(String(decoding:data,as:UTF8.self),forType:.string)
      }
    }
  }
  private func choose(_ base:Bool) {
    let panel = NSOpenPanel()
    panel.message = "Choose a complete original DV file. Only the verified prefix of damaged inputs can be examined."
    if panel.runModal() == .OK, let url = panel.url { review.set(url,base:base) }
  }
  private func publish(_ media:Bool) {
    let token = review.id, decisions = review.decisions
    let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true
    panel.message = "Choose the parent of a new folder. Source files are always retained."
    if panel.runModal() == .OK, let url = panel.url {
      guard review.id == token, decisions == review.decisions else { error = "Review changed. Recheck the selections."; return }
      do { try review.publish(url.appendingPathComponent("Speed review \(UUID())"),media:media) }
      catch { self.error = error.localizedDescription }
    }
  }
}
