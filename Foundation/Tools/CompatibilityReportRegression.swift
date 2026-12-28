// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
import AppKit
import SwiftUI

/// Real disclosure and button clicks with a process-specific pasteboard.
@main struct CompatibilityReportRegression {
  @MainActor static func main() async throws {
    guard RewindDVRuntimeOptions.hardwareDisabled else { exit(2) }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.finishLaunching()
    typealias ReportView = SanitizedCompatibilityReportView
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    func require(_ ok: Bool, _ item: String) throws {
      guard ok else { throw NSError(domain: "CompatibilityReport", code: 1,
        userInfo: [NSLocalizedDescriptionKey: item]) }
      print("PASS", item)
    }
    try require(RewindDVModel.driverAttachment(for: DriverBridgeError.serviceEnumerationFailed,
      requiredBuild: 207) == .unobserved, "failed discovery stays unknown")
    try require(RewindDVModel.driverAttachment(for: DriverBridgeError.noExactRequiredBuildService,
      requiredBuild: 207) == .noneAttached, "completed empty discovery is distinct")
    let model = RewindDVModel()
    let live = LiveMonitorModel(muteAudio: true)
    model.refreshDriver()
    let initial = model.sanitizedCompatibilityReport(live: live)
    try require(model.refreshAttempts == 0 && initial.contains("observed attached: unknown")
      && initial.contains("synthetic/offline") && initial.contains("- [ ]"), "offline startup")
    let changed = SanitizedCompatibilityReport.render(.init(requiredDriverBuild: 207,
      observedDriverAttachment: .ambiguousExact(build: 207, count: 2), hardwareDisabled: true))
    ReportView.testWriter = { ReportView.copyToPasteboard($0, pasteboard: board) }
    let window = NSWindow(contentRect: .init(x: 10, y: 10, width: 1060, height: 760),
      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    func content(_ report: String) -> some View {
      ReportView(reportMarkdown: report).equatable()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coordinateSpace(name: "offline-host")
    }
    let host = NSHostingView(rootView: content(initial))
    host.sizingOptions = []
    window.contentView = host
    window.alphaValue = 0.01
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil) }
    func press(_ id: String) async throws {
      try await Task.sleep(for: .milliseconds(180))
      window.displayIfNeeded()
      guard let frame = OfflineHitRegions.frames[id], !frame.isEmpty else {
        throw NSError(domain: "Missing button " + id, code: 2)
      }
      let point = host.convert(.init(x: frame.midX, y: frame.midY), to: nil)
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        window.sendEvent(event)
      }
      try await Task.sleep(for: .milliseconds(150))
    }
    let disclosure = "archive-section-Compatibility test report"
    let copy = "copy-sanitized-compatibility-report"
    try await press(disclosure)
    try await press(copy)
    try require(board.string(forType: .string)?.utf8.elementsEqual(initial.utf8) == true
      && OfflineHitRegions.frames["compatibility-report-copied-notice"] != nil, "exact initial preview copied")
    try await press(disclosure)
    window.setContentSize(.init(width: 850, height: 720))
    host.rootView = content(changed)
    try await press(disclosure)
    try await press(copy)
    try require(board.string(forType: .string)?.utf8.elementsEqual(changed.utf8) == true,
      "updated preview copied after resize and disclosure changes")
    ReportView.testWriter = { _ in false }
    try await press(copy)
    try require(OfflineHitRegions.frames["compatibility-report-copy-failed"] != nil,
      "failed write displays a failure notice")
  }
}
