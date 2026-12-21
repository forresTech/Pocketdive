// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Vision

#if VIEWER_TEST
@main struct ViewerTests {
  @MainActor static func main() async throws {
    let host = Process()
    host.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
      .deletingLastPathComponent().appendingPathComponent("demo-host")
    host.arguments = ["-demo"]
    let pipe = Pipe()
    host.standardOutput = pipe
    host.standardError = FileHandle.nullDevice
    try host.run()
    defer { host.terminate() }
    guard let synthetic = String(data: pipe.fileHandleForReading.availableData, encoding: .utf8),
          let peer = Peer(synthetic), peer.ip == "127.0.0.1", peer.name == "Test Mac"
    else { throw CocoaError(.fileReadCorruptFile) }
    var away = peer
    away.ip = "test.invalid"
    away.name = "Studio’s Mac mini"
    guard let code = away.pairingCode() else { throw CocoaError(.fileReadCorruptFile) }
    let scan = VNDetectBarcodesRequest()
    scan.symbologies = [.qr]
    try VNImageRequestHandler(cgImage: code).perform([scan])
    guard let value = scan.results?.first?.payloadStringValue, Peer(value) == away
    else { throw CocoaError(.fileReadCorruptFile) }
    print("PASS synthetic phone QR to Mac decoder")
    precondition(Vault.service.hasPrefix("local.pocketdive.viewer.test."))
    defer { SecItemDelete(Vault.query as CFDictionary) }
    try Vault.save([away])
    let saved = try Vault.read()
    precondition(saved == [away])
    try Vault.save([])
    let removed = try Vault.read()
    precondition(removed.isEmpty)
    print("PASS isolated Keychain save, read and forget")
    let link = Link()
    link.connect(peer)
    for _ in 0..<80 {
      if link.image != nil || !link.alert.isEmpty { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    guard let frame = link.image, frame.size.width > 0, !link.speaking else {
      print("No demo frame",link.alert)
      throw CocoaError(.fileReadCorruptFile)
    }
    let second = Link()
    second.connect(peer)
    try await Task.sleep(for: .seconds(1))
    precondition(second.image == nil && !second.alert.isEmpty && link.image != nil)
    link.close()
    precondition(link.selected == nil && link.image == nil)
    print("PASS pinned screen stream, one-session limit, muted start, disconnect")
    var wrong = peer
    wrong.pin = Data(repeating: 0, count: 32)
    link.connect(wrong)
    try await Task.sleep(for: .seconds(1))
    precondition(link.image == nil && !link.alert.isEmpty)
    print("PASS wrong pin rejected")
  }
}
#endif
