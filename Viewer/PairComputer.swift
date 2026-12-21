// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import SwiftUI
import Vision

struct PairComputer: View {
  let save: (Peer) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var camera = false
  @State private var waiting = false
  @State private var error = ""
  @State private var draft = ""
  @State private var peer: Peer?

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Pair a Computer").font(.title.bold())
      if let peer {
        Label(peer.name, systemImage: "desktopcomputer").font(.title2)
        Text(peer.ip).textSelection(.enabled)
        Text("Confirm the computer and address before saving its invitation in this Mac’s Keychain.")
          .foregroundStyle(.secondary)
      } else if camera {
        CameraView { value in
          camera = false
          if let value { read(value) } else { error = "Camera unavailable. Check System Settings or paste a private code." }
        }.frame(height: 245).clipShape(.rect(cornerRadius: 12))
        Text("Hold the QR code on your iPhone up to this Mac’s camera.").foregroundStyle(.secondary)
      } else {
        Text("Press and hold the computer in Pocketdive on your iPhone. Choose Pair a Mac Viewer, then Show Private Code. You can also use Pair iPhone on the host Mac.")
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Button("Scan QR Code", systemImage: "qrcode.viewfinder") {
          waiting = true
          error = ""
          Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            waiting = false
            if allowed { camera = true }
            else { error = "Allow camera access in System Settings or paste a private code." }
          }
        }.controlSize(.large).buttonStyle(.borderedProminent).disabled(waiting)
        Divider()
        SecureField("Or paste a private invitation", text: $draft)
          .textFieldStyle(.roundedBorder).onSubmit { read(draft) }
      }
      if !error.isEmpty { Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        if let peer {
          Button("Save Computer") { save(peer) }.keyboardShortcut(.defaultAction)
        } else if !camera {
          Button("Review") { read(draft) }.disabled(draft.isEmpty || waiting)
        }
      }
    }.padding(24).frame(width: 460)
  }

  private func read(_ code: String) {
    draft = ""
    guard let parsed = Peer(code) else { error = "Invalid Pocketdive code. Try again."; return }
    error = ""
    peer = parsed
  }
}

// Decode only camera frames in memory. No photo, clipboard copy or log of the invitation.
private struct CameraView: NSViewRepresentable {
  let received: (String?) -> Void
  func makeCoordinator() -> Scanner { Scanner(received) }
  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    let scanner = context.coordinator
    let preview = AVCaptureVideoPreviewLayer(session: scanner.session)
    preview.videoGravity = .resizeAspectFill
    view.wantsLayer = true
    view.layer = preview
    scanner.queue.async { scanner.start() }
    return view
  }
  func updateNSView(_ view: NSView, context: Context) {}
  static func dismantleNSView(_ view: NSView, coordinator: Scanner) {
    coordinator.received = nil
    coordinator.queue.async { coordinator.session.stopRunning() }
  }
}

private final class Scanner: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
  let session = AVCaptureSession()
  let queue = DispatchQueue(label: "Pocketdive QR scanner")
  var received: ((String?) -> Void)?
  private var next = Date.distantPast

  init(_ received: @escaping (String?) -> Void) { self.received = received }

  func start() {
    let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
      ?? AVCaptureDevice.default(for: .video)
    guard let device, let input = try? AVCaptureDeviceInput(device: device),
          session.canAddInput(input) else { finish(nil); return }
    session.addInput(input)
    let output = AVCaptureVideoDataOutput()
    output.alwaysDiscardsLateVideoFrames = true
    output.setSampleBufferDelegate(self, queue: queue)
    guard session.canAddOutput(output) else { finish(nil); return }
    session.addOutput(output)
    session.startRunning()
    if !session.isRunning { finish(nil) }
  }

  func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer,
                     from connection: AVCaptureConnection) {
    guard Date() >= next, let frame = CMSampleBufferGetImageBuffer(buffer) else { return }
    next = Date().addingTimeInterval(0.25)
    let request = VNDetectBarcodesRequest()
    request.symbologies = [.qr]
    try? VNImageRequestHandler(cvPixelBuffer: frame, options: [:]).perform([request])
    for code in request.results ?? [] {
      if let value = code.payloadStringValue, Peer(value) != nil { finish(value); return }
    }
  }
  private func finish(_ value: String?) {
    next = .distantFuture
    DispatchQueue.main.async { [weak self] in self?.received?(value) }
  }
}
