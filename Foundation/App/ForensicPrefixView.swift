// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
import AppKit
import SwiftUI

@MainActor final class ForensicPrefixModel: ObservableObject {
  @Published private(set) var busy = false
  @Published private(set) var message = "Recover a recorded durable prefix from an interrupted raw flight. Never a clean or whole-tape completion."
  @Published private(set) var fraction = 0.0
  @Published private(set) var output: URL?
  @Published private(set) var receipt: DVForensicPrefix.Receipt?
  @Published private(set) var preselectedSource: URL?
  @Published private(set) var destinationError: String?
  @Published private(set) var handoffRequestID: UUID?
  private var preselectedAccessRoot: URL?
  private var task: Task<Void, Never>?
  private var id = UUID()

  func cancel() { task?.cancel() }

  func clearPreselectedFlight() {
    preselectedSource = nil
    preselectedAccessRoot = nil
    destinationError = nil
    handoffRequestID = nil
  }

  @discardableResult
  func preselectFlight(_ source: URL, accessRoot: URL? = nil, expand: Bool = false) -> Bool {
    guard !busy else { return false }
    let scopes = Self.uniqueURLs([accessRoot, source])
    let grants = scopes.filter { $0.startAccessingSecurityScopedResource() }
    defer { for url in grants { url.stopAccessingSecurityScopedResource() } }
    guard DVForensicPrefix.hasReadableEvidence(in: source) else {
      clearPreselectedFlight()
      return false
    }
    preselectedSource = source
    preselectedAccessRoot = accessRoot
    destinationError = nil
    if expand { handoffRequestID = UUID() }
    return true
  }

  @discardableResult
  func openHandoff(for source: URL, accessRoot: URL? = nil) -> Bool {
    guard !busy else { return false }
    let available = preselectFlight(source, accessRoot: accessRoot, expand: true)
    if !available {
      handoffRequestID = UUID()
      message = "The ended flight folder is not currently accessible. Choose the folder containing receive.records.raw and flight.ndjson manually."
    }
    return available
  }

  func ensurePreselectedAccess() -> Bool {
    guard let source = preselectedSource else { return false }
    let scopes = Self.uniqueURLs([preselectedAccessRoot, source])
    let grants = scopes.filter { $0.startAccessingSecurityScopedResource() }
    defer { for url in grants { url.stopAccessingSecurityScopedResource() } }
    guard DVForensicPrefix.hasReadableEvidence(in: source) else {
      clearPreselectedFlight()
      message = "The preselected flight folder is no longer accessible. Choose the ended flight folder manually."
      return false
    }
    return true
  }

  static func validateDestination(source: URL, parent: URL, destination: URL) -> String? {
    if let refusal = DVForensicPrefix.destinationRefusal(source: source, destinationParent: parent) {
      return refusal
    }
    if DVGentleRecovery.isWithin(destination, directory: source) {
      return "Destination cannot be inside the original flight folder. Choose a folder outside the original flight (for example, its parent folder). Original flight unchanged."
    }
    return nil
  }

  func matchesPreselected(_ url: URL?) -> Bool {
    guard let preselectedSource, let url else { return false }
    return preselectedSource.standardizedFileURL.path == url.standardizedFileURL.path
  }

  private static func uniqueURLs(_ urls: [URL?]) -> [URL] {
    var seen = Set<String>()
    var result: [URL] = []
    for case let url? in urls {
      if seen.insert(url.standardizedFileURL.path).inserted { result.append(url) }
    }
    return result
  }

  func recover(source: URL, parent: URL, sourceAccessRoot: URL? = nil) {
    guard !busy else { return }
    let effectiveAccessRoot = sourceAccessRoot
      ?? (matchesPreselected(source) ? preselectedAccessRoot : nil)
    let scopes = Self.uniqueURLs([effectiveAccessRoot, source, parent])
    let grants = scopes.filter { $0.startAccessingSecurityScopedResource() }
    let destination = parent.appendingPathComponent("Incomplete-prefix-\(UUID().uuidString)")
    if let refusal = Self.validateDestination(source: source, parent: parent, destination: destination) {
      for url in grants { url.stopAccessingSecurityScopedResource() }
      destinationError = refusal
      output = nil; receipt = nil; fraction = 0
      message = "Recovery not started: \(refusal)"
      return
    }
    destinationError = nil
    busy = true; output = nil; receipt = nil; fraction = 0; id = UUID()
    let operation = id
    message = "Checking original flight and durable-prefix evidence…"
    task = Task {
      defer { busy = false; task = nil; for url in grants { url.stopAccessingSecurityScopedResource() } }
      let updates = AsyncStream<(String, UInt64, UInt64)>.makeStream(bufferingPolicy: .bufferingNewest(1))
      let worker = Task.detached(priority: .utility) {
        defer { updates.continuation.finish() }
        return try DVForensicPrefix.export(source: source, destination: destination) { stage, done, total in
          updates.continuation.yield((stage, done, total))
        }
      }
      do {
        let result = try await withTaskCancellationHandler {
          for await (stage, done, total) in updates.stream where id == operation {
            message = stage; fraction = Double(done) / Double(max(1, total))
          }
          return try await worker.value
        } onCancel: { worker.cancel() }
        receipt = result; output = destination; fraction = 1
        message = "INCOMPLETE ACQUISITION — verified prefix recovered. \(result.completeFrames) complete frames; \(result.unverifiedTailBytes) trailing bytes excluded as unverified. This does not establish a complete capture or pristine tape content."
      } catch {
        message = "Recovery incomplete: \(error.localizedDescription). Original flight unchanged. Any partial destination is not a completed recovery."
        if FileManager.default.fileExists(atPath: destination.path) { output = destination }
      }
    }
  }
}

struct ForensicPrefixView: View {
  @ObservedObject var model: ForensicPrefixModel
  let available: Bool
  @State private var stopped = false
  var body: some View {
    ArchiveSection("Interrupted-flight recovery", expandTrigger: model.handoffRequestID) {
      VStack(alignment: .leading, spacing: 10) {
        Text("Separate forensic export: original raw flight, checkpoint journal and byte provenance remain intact. Unverified tail bytes are not silently recovered or discarded from the original.").font(.caption)
        if let preselected = model.preselectedSource {
          VStack(alignment: .leading, spacing: 4) {
            Text("Ended flight ready: \(preselected.lastPathComponent)")
              .font(.callout.weight(.semibold))
            Text(preselected.path)
              .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            Text("Choose a destination folder outside this flight folder. Original flight files stay unchanged.")
              .font(.caption).foregroundStyle(.secondary)
          }
          .padding(10).frame(maxWidth: .infinity, alignment: .leading)
          .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
          .accessibilityIdentifier("forensic-prefix-selected-flight")
        }
        Toggle("The flight has ended; capture and monitoring are idle", isOn: $stopped)
          .disabled(model.busy)
          .accessibilityIdentifier("forensic-prefix-idle-confirmation")
        HStack {
          if model.preselectedSource != nil {
            Button("Choose destination & recover…") { chooseDestinationAndRecover() }
              .disabled(!available || !stopped || model.busy)
              .accessibilityIdentifier("forensic-prefix-recover")
            Button("Choose different flight…") { chooseSourceAndRecover() }
              .disabled(!available || !stopped || model.busy)
              .accessibilityIdentifier("forensic-prefix-choose-different")
          } else {
            Button("Recover verified prefix…") { chooseSourceAndRecover() }
              .disabled(!available || !stopped || model.busy)
              .accessibilityIdentifier("forensic-prefix-recover")
          }
          if model.busy { Button("Cancel recovery") { model.cancel() } }
          if let output = model.output { Button("Show recovery evidence") { NSWorkspace.shared.activateFileViewerSelecting([output]) } }
        }
        if let destinationError = model.destinationError {
          HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red)
            Text(destinationError).foregroundStyle(.red).textSelection(.enabled)
          }
          .font(.callout)
          .padding(10).frame(maxWidth: .infinity, alignment: .leading)
          .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
          .accessibilityIdentifier("forensic-prefix-destination-error")
        }
        if model.busy { ProgressView(value: model.fraction) }
        if model.destinationError == nil {
          Text(model.message).foregroundStyle(.orange).textSelection(.enabled)
            .accessibilityIdentifier("forensic-prefix-status")
        }
        if let receipt = model.receipt {
          Text("Known dropped packets: \(receipt.knownDroppedPackets) · continuity events: \(receipt.continuityEvents) · incomplete frames: \(receipt.incompleteFrames). Counts cover this prefix only.").font(.caption)
        }
      }
      .onChange(of: available) { _, isAvailable in
        if !isAvailable { stopped = false }
      }
      .onChange(of: model.preselectedSource) { _, _ in
        stopped = false
      }
      .onChange(of: model.handoffRequestID) { _, _ in
        stopped = false
      }
    }
  }

  private func chooseDestination(for original: URL) -> URL? {
    let target = NSOpenPanel()
    target.canChooseFiles = false
    target.canChooseDirectories = true
    // The panel opens before containment validation. It must not create
    // directories while browsing inside the source flight.
    target.canCreateDirectories = false
    target.allowsMultipleSelection = false
    target.directoryURL = original.deletingLastPathComponent()
    target.prompt = "Choose destination"
    target.message = "Choose a destination folder outside the original flight (not the flight folder itself or a folder inside it). A new, uniquely named recovery folder will be created."
    guard target.runModal() == .OK else { return nil }
    return target.url
  }

  private func chooseDestinationAndRecover() {
    guard available, stopped, !model.busy else { return }
    guard model.ensurePreselectedAccess(), let original = model.preselectedSource else { return }
    guard let parent = chooseDestination(for: original) else { return }
    guard available, stopped, !model.busy else { return }
    model.recover(source: original, parent: parent)
  }

  private func chooseSourceAndRecover() {
    guard available, stopped, !model.busy else { return }
    let source = NSOpenPanel()
    source.canChooseFiles = false
    source.canChooseDirectories = true
    source.allowsMultipleSelection = false
    source.message = "Choose the ended flight folder containing receive.records.raw and flight.ndjson."
    guard source.runModal() == .OK, let original = source.url else { return }
    guard available, stopped, !model.busy else { return }
    guard let parent = chooseDestination(for: original) else { return }
    guard available, stopped, !model.busy else { return }
    model.recover(source: original, parent: parent)
  }
}
