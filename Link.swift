// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import CryptoKit
import CoreImage
import Network
import SwiftUI
#if os(iOS)
import VisionKit
typealias ViewerImage = UIImage
#else
import AppKit
typealias ViewerImage = NSImage
#endif

struct Peer: Codable, Identifiable, Equatable {
  var name: String, ip: String, os: String, pin: Data, secret: String
  var id: Data { pin }
  var away: Bool { IPv4Address(ip) == nil }

  #if os(iOS) || VIEWER_TEST
  // Only render this in the authenticated pairing sheet. It grants ongoing access.
  private var invitation: String {
    func encode(_ data: Data) -> String {
      data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    return [away ? "R2" : "R1", ip, os, encode(Data(name.utf8)), encode(pin), secret].joined(separator: ":")
  }

  func pairingCode() -> CGImage? {
    guard let filter = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(invitation.utf8)]),
          let image = filter.outputImage else { return nil }
    let scaled = image.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
    return CIContext().createCGImage(scaled, from: scaled.extent)
  }
  #endif

  func status() async -> String {
    guard away, let url = URL(string: "https://"+ip+"/status") else { return "Local network" }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
    let ticket = SHA256.hash(data: Data(("pocketdive/status/"+secret).utf8))
    request.setValue(ticket.map { String(format: "%02x", $0) }.joined(), forHTTPHeaderField: "Authorization")
    do {
      let (_, response) = try await URLSession.shared.data(for: request)
      switch (response as? HTTPURLResponse)?.statusCode {
      case 204: return "Online"
      case 409: return "In use"
      case 404: return "Offline"
      default: return "Unavailable"
      }
    } catch { return "Unreachable" }
  }
  init?(_ invitation: String) {
    let a = invitation.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ":")
    func decode(_ s: String) -> Data? {
      Data(
        base64Encoded: s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(
          of: "_", with: "/") + String(repeating: "=", count: (4 - s.count % 4) % 4))
    }
    guard a.count == 6, (a[0] == "R1" && IPv4Address(a[1]) != nil) ||
      (a[0] == "R2" && a[1].wholeMatch(of: #/^[a-z0-9][a-z0-9.-]{1,240}[.][a-z]{2,24}$/#) != nil),
      ["darwin", "windows"].contains(a[2]),
      let label = decode(a[3]), let name = String(data: label, encoding: .utf8), !name.isEmpty,
      let p = decode(a[4]), p.count == 32, decode(a[5])?.count == 32, a[5].count == 43
    else { return nil }
    self.name = name
    ip = a[1]
    os = a[2]
    pin = p
    secret = a[5]
  }
}
enum Vault {
  #if VIEWER_TEST
  static let service = "local.pocketdive.viewer.test." + UUID().uuidString
  #elseif os(macOS)
  static let service = "local.pocketdive.viewer.peers"
  #else
  static let service = "local.pocketdive.peers"
  #endif
  static let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
    kSecAttrAccount as String: "devices",
  ]
  static func read() throws -> [Peer] {
    var q = query
    q[kSecReturnData as String] = true
    var result: CFTypeRef?
    let s = SecItemCopyMatching(q as CFDictionary, &result)
    if s == errSecItemNotFound { return [] }
    guard s == errSecSuccess, let d = result as? Data else {
      throw CocoaError(.fileReadNoPermission)
    }
    return try JSONDecoder().decode([Peer].self, from: d)
  }
  static func save(_ list: [Peer]) throws {
    var values: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(list)]
    #if os(iOS)
    values[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    #endif
    var s = SecItemUpdate(query as CFDictionary, values as CFDictionary)
    if s == errSecItemNotFound { s = SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil) }
    guard s == errSecSuccess else { throw CocoaError(.fileWriteNoPermission) }
  }
}
final class Pin: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  let expected: Data
  init(_ data: Data) { expected = data }
  func urlSession(
    _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
      let trust = challenge.protectionSpace.serverTrust,
      let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
      Data(SHA256.hash(data: SecCertificateCopyData(leaf) as Data)) == expected
    else {
      completionHandler(.cancelAuthenticationChallenge, nil)
      return
    }
    completionHandler(.useCredential, URLCredential(trust: trust))
  }
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
}
final class Voice {
  let engine = AVAudioEngine()
  let limit = DispatchSemaphore(value: 4)
  func start(_ socket: URLSessionWebSocketTask) throws {
    #if os(iOS)
    let a = AVAudioSession.sharedInstance()
    // The iOS 18 SDK calls the same hands-free microphone option allowBluetooth.
    #if compiler(>=6.2)
      try a.setCategory(.playAndRecord, options: [.allowBluetoothHFP, .defaultToSpeaker, .mixWithOthers])
    #else
      try a.setCategory(.playAndRecord, options: [.allowBluetooth, .defaultToSpeaker, .mixWithOthers])
    #endif
    try a.setActive(true)
    #endif
    let source = engine.inputNode
    let f = source.outputFormat(forBus: 0)
    guard f.sampleRate > 0, f.channelCount > 0,
      let dest = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: 24000, channels: 1, interleaved: false),
      let converter = AVAudioConverter(from: f, to: dest)
    else { throw CocoaError(.featureUnsupported) }
    let gate = limit
    source.installTap(onBus: 0, bufferSize: 960, format: f) { buf, _ in
      guard let out = AVAudioPCMBuffer(pcmFormat: dest, frameCapacity: 4096) else { return }
      var supplied = false
      let status = converter.convert(to: out, error: nil) { _, state in
        if supplied {
          state.pointee = .noDataNow
          return nil
        }
        supplied = true
        state.pointee = .haveData
        return buf
      }
      guard status != .error, out.frameLength > 0, let p = out.int16ChannelData,
        gate.wait(timeout: .now()) == .success
      else { return }
      socket.send(.data(Data(bytes: p[0], count: Int(out.frameLength) * 2))) { _ in gate.signal() }
    }
    try engine.start()
  }
  func stop() {
    engine.stop()
    engine.inputNode.removeTap(onBus: 0)
    #if os(iOS)
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    #endif
  }
}
@MainActor final class Link: ObservableObject {
  @Published var list: [Peer] = []
  @Published var selected: Peer?
  @Published var image: ViewerImage?
  @Published var alert = ""
  @Published var speaking = false
  @Published var route = ""
  @Published var micState = ""
  private var micTimeout: Task<Void, Never>?
  private var task: URLSessionWebSocketTask?
  private var session: URLSession?
  private var voice: Voice?
  private var timeout: Task<Void, Never>?
  private var last = Date()
  private var audioOnly = false
  private var framePending = false

  func unlockViewer() {
    do { list = try Vault.read() } catch { alert = "Unlock your device to read paired computers." }
    guard audioOnly else { return }
    audioOnly = false
    requestFrame()
  }
  func enterBackground() {
    list = []
    guard speaking, selected?.away == true else {
      close()
      return
    }
    audioOnly = true
  }
  private func requestFrame() {
    guard !audioOnly, !framePending, task != nil else { return }
    framePending = true
    send(.frame)
  }
  func save(_ peers: [Peer]) {
    do {
      try Vault.save(peers)
      list = peers
    } catch { alert = "Could not save to Keychain." }
  }
  func add(_ text: String) {
    guard let p = Peer(text) else {
      alert = "Invalid invitation. Scan the host QR or paste the entire private code."
      return
    }
    save(list.filter { $0.id != p.id } + [p])
  }
  func connect(_ p: Peer) {
    #if os(iOS)
    guard !QuickRecorder.shared.active else { alert = "Finish your Quick Task first."; return }
    #endif
    close()
    let port = p.away ? PocketConnect(p.ip, p.secret) : 49721
    guard port > 0 else { alert = "Unable to start the connection."; return }
    let host = p.away ? "127.0.0.1" : p.ip
    selected = p
    last = Date()
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 18
    config.urlCredentialStorage = nil
    let s = URLSession(configuration: config, delegate: Pin(p.pin), delegateQueue: nil)
    session = s
    var req = URLRequest(url: URL(string: "wss://" + host + ":\(port)/session")!)
    req.setValue("Bearer " + p.secret, forHTTPHeaderField: "Authorization")
    let t = s.webSocketTask(with: req)
    task = t
    t.resume()
    requestFrame()
    timeout = Task { [self] in
      var nextPing = Date()
      while task === t {
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        guard task === t else { return }
        if Date().timeIntervalSince(last) > (image == nil ? 20 : 10) {
          close()
          alert = "Connection timed out. Check your network and host."
          return
        }
        // No frame acknowledgments while locked. Check the same pinned socket.
        if audioOnly && Date() >= nextPing {
          nextPing = Date().addingTimeInterval(3)
          t.sendPing { [weak self] error in
            Task { @MainActor in
              guard let self, self.task === t, self.audioOnly, error == nil else { return }
              self.last = Date()
            }
          }
        }
      }
    }
    Task {
      do {
        while task === t {
          let packet = try await t.receive()
          guard task === t else { return }
          switch packet {
          case .data(let data):
            guard let img = ViewerImage(data: data) else { throw URLError(.cannotDecodeContentData) }
            image = img
            receivedFrame()
          case .string(let message):
            switch message {
            case "direct": route = "Direct"; continue
            case "relay": route = "Relay"; continue
            case "same": receivedFrame(); continue
            case "listening":
              if speaking { micTimeout?.cancel(); micState = "Skydive is listening" }
              continue
            case "muted":
              if !speaking { micState = "Mic off" }
              continue
            case "unknown": if !speaking { micState = "Check Skydive’s mic" }; continue
            case "unavailable":
              if speaking { mute(); alert = "Skydive couldn’t start. Check the Mac’s voice setup." }
              continue
            default: break
            }
            if message.hasPrefix("Audio") { mute() }
            if message.hasPrefix("Screen") { close() }
            alert = message
          @unknown default: break
          }
        }
      } catch {
        if task === t {
          close()
          alert =
            "Connection failed. Check that the host is running, reachable and free. Pair again if its address or key changed."
        }
      }
    }
  }
  private func receivedFrame() {
    // Keep the last image across a pause. The host can reply "same" on resume.
    framePending = false
    last = Date()
    requestFrame()
  }
  private enum Request:String {case frame, mic, mute}
  private func send(_ op: Request) {
    guard let t = task else { return }
    let obj = ["op":op.rawValue]
    guard let d = try? JSONSerialization.data(withJSONObject: obj) else { return }
    t.send(.string(String(decoding: d, as: UTF8.self))) { _ in }
  }
  func close() {
    audioOnly = false
    framePending = false
    stopVoice()
    timeout?.cancel()
    timeout = nil
    task?.cancel(with: .goingAway, reason: nil)
    task = nil
    session?.invalidateAndCancel()
    session = nil
    image = nil
    route = ""
    micState = ""
    selected = nil
  }
  func toggle() async {
    if speaking {
      mute()
      return
    }
    guard let t = task else { return }
    #if os(macOS)
    let allowed = await AVCaptureDevice.requestAccess(for: .audio)
    guard t === task, !speaking, NSApp.isActive else { return }
    guard allowed else { alert = "Allow microphone access in System Settings."; return }
    #else
    let allowed = await AVAudioApplication.requestRecordPermission()
    guard t === task, !speaking, UIApplication.shared.applicationState == .active else { return }
    guard allowed else {
      alert = "Allow microphone access in iPhone Settings."
      return
    }
    #endif
    let v = Voice()
    voice = v
    send(.mic)
    do {
      try v.start(t)
      speaking = true
      if selected?.away == true {
        micState = "Starting Skydive…"
        micTimeout = Task {
          do { try await Task.sleep(for: .seconds(18)) } catch { return }
          if speaking && task === t { mute(); alert = "Skydive didn’t confirm listening. Your mic is off." }
        }
      }
    } catch {
      mute()
      alert = "Microphone unavailable."
    }
  }
  func mute() {
    if audioOnly { close() } else { stopVoice() }
  }
  private func stopVoice() {
    micTimeout?.cancel()
    if speaking && selected?.away == true { micState = "Mic off" }
    if let v = voice {
      v.stop()
      voice = nil
      send(.mute)
    }
    speaking = false
  }
}
#if os(iOS)
struct Scan: UIViewControllerRepresentable {
  var found: (String) -> Void
  final class Handler: NSObject, DataScannerViewControllerDelegate {
    let done: (String) -> Void
    var consumed = false
    init(_ done: @escaping (String) -> Void) { self.done = done }
    func dataScanner(
      _ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
      allItems: [RecognizedItem]
    ) {
      for item in addedItems {
        if !consumed, case .barcode(let b) = item, let s = b.payloadStringValue, s.hasPrefix("R1:") || s.hasPrefix("R2:")
        {
          consumed = true
          dataScanner.stopScanning()
          done(s)
        }
      }
    }
  }
  func makeCoordinator() -> Handler { Handler(found) }
  func makeUIViewController(context: Context) -> DataScannerViewController {
    let v = DataScannerViewController(
      recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
    v.delegate = context.coordinator
    Task { try? v.startScanning() }
    return v
  }
  func updateUIViewController(_ v: DataScannerViewController, context: Context) {}
}
#endif
