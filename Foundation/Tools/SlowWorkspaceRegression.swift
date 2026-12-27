// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
import SwiftUI
import AppKit

@main struct SlowWorkspaceRegression {
  @MainActor static func main() async {
    do { try await exercise() }
    catch { print("FAIL",error.localizedDescription); exit(1) }
  }
  @MainActor static func exercise() async throws {
    guard RewindDVRuntimeOptions.hardwareDisabled else { exit(2) }
    let app = NSApplication.shared; app.finishLaunching()
    app.setActivationPolicy(.accessory)
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:parent,withIntermediateDirectories:false)
    defer { try? FileManager.default.removeItem(at:parent) }
    func require(_ test: Bool, _ text:String) throws {
      guard test else { throw NSError(domain:"offline",code:1,userInfo:[NSLocalizedDescriptionKey:text]) }
      print("PASS",text)
    }
    let x = parent.appendingPathComponent("base.dv"), y = parent.appendingPathComponent("repeat.dv")
    let output = parent.appendingPathComponent("out")
    var base = Data(), donor = Data(), truth = Data()
    for i in 0..<9 {
      var f = MultiPassUIRegression.fixture(i+1,damaged:false)
      f.replaceSubrange(83..<91,with:[0x80,0,0xff,0x13,UInt8(i),0,0,0])
      for n in [7,16,45] { f[n*80+20] = UInt8(i+1) }
      for j in stride(from:0,to:f.count,by:80) where f[j] >> 5 == 3 {
        if f[j+3] == 0x51 { f[j+5] = 0xcf }
        for k in 8..<80 { f[j+k] = UInt8(1+(i*7+j/80+k)%109) }
      }
      truth.append(f); donor.append(f); donor.append(f)
      if i == 4 { f[563] = 0xa0; f[580] = 201 }
      base.append(f)
    }
    try base.write(to:x); try donor.write(to:y)
    let model = RewindDVModel(), review = model.speedReview, map = TapeEvidenceMapModel(), surgery = SurgeryModel()
    model.slowHistory = .init()
    let live = LiveMonitorModel(muteAudio:true), job = WholeTapeCaptureModel(), installer = SystemExtensionInstaller()
    let playback = OfflineDVPlaybackModel(), recovery = GentleRecoveryModel(), multi = MultiPassModel(), prefix = ForensicPrefixModel()
    func execute(_ name:String,_ args:[String:String]=[:]) throws -> [String:Any] {
      try RewindDVCommandBridge.execute(.init(name:name,arguments:args),model:model,playback:playback,surgery:surgery,
        live:live,wholeTape:job,installer:installer,tapeMap:map,recovery:recovery,multiPass:multi,forensicPrefix:prefix,
        requestActivation:{ fatalError("offline activation") })
    }
    func settle() async throws {
      let until = ContinuousClock.now.advanced(by:.seconds(15))
      repeat { try await Task.sleep(for:.milliseconds(100)) } while review.busy && ContinuousClock.now < until
      try require(!review.busy,"operation terminated")
    }
    let window = NSWindow(contentRect:NSRect(x:32,y:0,width:1120,height:840),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView:SpeedReviewView(review:review,model:model,map:map,surgery:surgery).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).coordinateSpace(name:"offline-host"))
    host.sizingOptions = []; window.contentView = host; window.alphaValue = 0.01; window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil) }
    func press(_ id:String) async throws {
      try await Task.sleep(for:.milliseconds(100))
      window.displayIfNeeded()
      guard let region = OfflineHitRegions.frames[id], !region.isEmpty else {
        throw DVSpeedAnalysis.error("could not locate \(id) · \(review.message)")
      }
      let location = host.convert(NSPoint(x:region.midX,y:region.midY),to:nil)
      for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
        let event = NSEvent.mouseEvent(with:type,location:location,modifierFlags:[],
          timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
          context:nil,eventNumber:1,clickCount:1,pressure:1)!
        window.sendEvent(event)
      }
      try await Task.sleep(for:.milliseconds(160)); print("Click",id,location,host.frame,review.message)
    }
    review.set(x,base:true,range:4..<5); review.set(y,base:false); review.context = .dvSP
    let header = "archive-section-Multi-Pass · variable-speed comparison"
    try await press(header)
    try await press("speed-compare")
    window.setContentSize(.init(width:920,height:800))
    try await settle()
    try require(review.report?.reviewable.count == 1,"one eligible candidate \(review.message) \(review.report?.candidates.map(\.reason) ?? [])")
    try await press("speed-choice-video")
    try await press(header); try await press(header)
    try require(review.canExport && review.decisions[4] == .video,"review survives resize and collapse")
    let id = review.id.uuidString
    _ = try execute("speed.export",["id":id,"kind":"derivative","destination":output.path])
    try await settle()
    let result = try Data(contentsOf:output.appendingPathComponent("speed-derivative.dv"))
    try require(result == truth,"independent ground truth after GUI choice and CLI export")
    let args = ["reference":x.path,"received":y.path,"context":"dvSP"]
    _ = try execute("speed.compare",args)
    let blocked = (try? execute("map.open",["directory":parent.path])) == nil
    try require(blocked,"simultaneous map mutation denied")
    _ = try execute("speed.cancel",["id":review.id.uuidString])
    try await settle()
    try require(review.report == nil,"cancelled review unusable")
    _ = try execute("speed.compare",args)
    try await settle()
    let status = try execute("speed.status",["candidate":"0","run":"1"])
    try require(status["candidate"] != nil && status["run"] != nil,"typed review status")
    try require((try? execute("speed.choose",["id":id,"frame":"4","choice":"video"])) == nil,"stale decision denied")
    _ = try execute("speed.choose",["id":review.id.uuidString,"frame":"4","choice":"video"])
    let summary = try JSONSerialization.data(withJSONObject:execute("speed.summary"))
    try require(!String(decoding:summary,as:UTF8.self).contains(parent.path),"no path in summary")
    try require((try? execute("slow.inquire",["guid":"1","stopped":"true"])) == nil && !job.active,"motion and inquiry disabled")
    try require(try Data(contentsOf:x) == base && Data(contentsOf:y) == donor,"originals intact")
  }
}
