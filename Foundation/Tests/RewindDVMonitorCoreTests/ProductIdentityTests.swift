import Foundation
import Testing
@testable import RewindDVMonitorCore

@Test func canonicalHostMetadataFailsClosedOnComponentMismatch() {
  let info = [
    "CFBundleShortVersionString": ProductIdentity.version,
    "CFBundleVersion": ProductIdentity.appBuild,
    "RewindDVProductVersion": ProductIdentity.version,
    "RewindDVReleaseChannel": ProductIdentity.channel,
    "RewindDVRequiredDriverBuild": ProductIdentity.driverBuild,
    "RewindDVRequiredDriverVersion": ProductIdentity.driverVersion,
  ]
  #expect(ProductIdentity.matchesHost(info))
  for (key, expected) in info {
    var changed = info
    changed[key] = expected + "-different"
    #expect(!ProductIdentity.matchesHost(changed))
    changed.removeValue(forKey: key)
    #expect(!ProductIdentity.matchesHost(changed))
  }
  #expect(ProductIdentity.display == "rewindDV \(ProductIdentity.version) (\(ProductIdentity.channel.capitalized))")
  if ProductIdentity.version != ProductIdentity.driverVersion {
    var relabeledDriver = info
    relabeledDriver["RewindDVRequiredDriverVersion"] = ProductIdentity.version
    #expect(!ProductIdentity.matchesHost(relabeledDriver))
  }
  #expect(ProductIdentity.appBuild != ProductIdentity.driverBuild)
}
