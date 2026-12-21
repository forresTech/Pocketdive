// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import LocalAuthentication
import SwiftUI
import UIKit
import VisionKit

let ocean = Color(red: 0.32, green: 0.68, blue: 1)
let ink = Color(red: 0.05, green: 0.098, blue: 0.17)
let panel = Color.white.opacity(0.065)
let args = CommandLine.arguments
@main struct Pocketdive: App {
  var body: some Scene { WindowGroup { AppLock().preferredColorScheme(.dark) } }
}

// An active voice session can outlive the authenticated viewer.
private struct AppLock: View {
  @Environment(\.scenePhase) private var phase
  @StateObject private var link = Link()
  @State private var unlocked = false
  @State private var context: LAContext?
  @State private var promptOnActivation = true
  @State private var message = ""

  var body: some View {
    ZStack {
      ink.ignoresSafeArea()
      if unlocked {
        Home(link: link)
      } else {
        VStack(spacing: 18) {
          Image(systemName: "lock.fill").font(.system(size: 36)).foregroundStyle(ocean)
          Text("Pocketdive is locked").font(.title2.bold())
          if link.speaking {
            Label("Microphone is on", systemImage: "mic.fill").foregroundStyle(ocean)
            Button("End voice session", role: .destructive) { link.close() }
              .buttonStyle(.bordered)
          }
          if !message.isEmpty {
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
          }
          Button("Unlock Pocketdive", action: unlock)
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            .controlSize(.large).tint(ocean).foregroundStyle(ink)
            .disabled(context != nil)
        }.padding(28)
      }
    }
    .onAppear { QuickRecorder.shared.viewer = link }
    .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
      if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
        link.mute()
      }
    }
    .onChange(of: phase, initial: true) {
      // The system prompt itself can cause a temporary inactive phase.
      if phase == .background {
        unlocked = false
        link.enterBackground()
        context?.invalidate()
        context = nil
        promptOnActivation = true
        message = ""
      } else if phase == .active && promptOnActivation {
        unlock()
      }
    }
  }

  private func unlock() {
    guard phase == .active, !unlocked, context == nil else { return }
    promptOnActivation = false
    message = ""
    let attempt = LAContext()
    context = attempt
    Task { @MainActor in
      do {
        let success = try await attempt.evaluatePolicy(
          .deviceOwnerAuthentication, localizedReason: "Unlock Pocketdive to access your computers.")
        guard context === attempt else { return }
        if success {
          link.unlockViewer()
          unlocked = true
        }
      } catch {
        guard context === attempt else { return }
        if let error = error as? LAError, error.code == .passcodeNotSet {
          message = "Set a passcode in iPhone Settings to unlock Pocketdive."
        } else {
          message = "Unlock to access your computers."
        }
      }
      context = nil
    }
  }
}
private let sky = Bundle.main.path(forResource: "sky", ofType: "webp")
  .flatMap { UIImage(contentsOfFile: $0) }

struct PocketdiveSky: View {
  var focusOnParachute = false
  var body: some View {
    GeometryReader { proxy in
      if let sky {
        // Keep the canopy centered when the artwork becomes a tall side panel.
        let width = max(proxy.size.width, proxy.size.height * sky.size.width / sky.size.height)
        let crop = min(width - proxy.size.width, max(0, width * 0.73 - proxy.size.width / 2))
        Image(uiImage: sky).resizable().scaledToFill()
          .frame(width: width, height: proxy.size.height)
          .offset(x: focusOnParachute ? -crop : (proxy.size.width - width) / 2)
          .frame(width: proxy.size.width, alignment: .leading).clipped()
      } else {
        LinearGradient(colors: [.blue, .indigo], startPoint: .top, endPoint: .bottom)
      }
    }
  }
}
struct Monitor: View {
  let i: Int
  var body: some View {
    VStack(spacing: 0) {
      PocketdiveSky().frame(width: 82, height: 51).clipShape(.rect(cornerRadius: 4))
        .padding(3).background(.black, in: .rect(cornerRadius: 6)).overlay(
          RoundedRectangle(cornerRadius: 6).stroke(.gray))
      if i != 0 { Rectangle().fill(.gray).frame(width: 11, height: 7) }
      Capsule().fill(
        .linearGradient(colors: [.gray, .white, .gray], startPoint: .leading, endPoint: .trailing)
      ).frame(width: i == 0 ? 99 : 38, height: 4)
    }.frame(width: 100).saturation(i == 2 ? 0 : 1).opacity(i == 2 ? 0.45 : 1)
  }
}
struct Home: View {
  @ObservedObject var link: Link
  @State private var statuses: [Data: String] = [:]
  @State private var settings = false
  @State var pair = false
  @State var scan = false
  @State var code = ""
  @State var remove: Peer?
  @State private var transfer: Peer?
  @State private var zoomRequest = 0
  @Environment(\.scenePhase) var phase
  var body: some View {
    ZStack {
      ink.ignoresSafeArea()
      if let p = link.selected { session(p) } else { devices }
      if phase != .active { ink.ignoresSafeArea() }
    }.buttonStyle(.plain).tint(ocean)
      .sheet(item: $transfer) { ViewerPairing(peer: $0) }
      .sheet(isPresented: $settings) {
        QuickSettings(peers: link.list.filter { $0.away && $0.os == "darwin" })
          .opacity(phase == .active ? 1 : 0)
      }
      .sheet(
        isPresented: $pair,
        onDismiss: {
          code = ""
          scan = false
        }
      ) { pairing.opacity(phase == .active ? 1 : 0) }
      .alert(
        "Pocketdive", isPresented: Binding(get: { !link.alert.isEmpty }, set: { _ in link.alert = "" })
      ) {
        Button("OK") { link.alert = "" }
      } message: {
        Text(link.alert)
      }
      .confirmationDialog(
        "Forget this computer?",
        isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }),
        presenting: remove
      ) { p in
        Button("Forget " + p.name, role: .destructive) {
          link.save(link.list.filter { $0.id != p.id })
        }
      }
      .task {
        #if targetEnvironment(simulator)
          guard link.selected == nil else { return }
          if let s = args.last, let p = Peer(s), p.ip == "127.0.0.1" { link.connect(p) }
          #if DEBUG
          let demo = FileManager.default.temporaryDirectory.appendingPathComponent("synthetic-invite")
          if let s = try? String(contentsOf: demo, encoding: .utf8), let p = Peer(s), p.name == "Test Mac" {
            try? FileManager.default.removeItem(at: demo)
            link.connect(p)
          }
          #endif
        #endif
      }
  }
  var pairing: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Text("Pair a computer").font(.title.bold())
        Spacer()
        Button("Close") { pair = false }
      }
      if scan {
        Scan {
          code = $0
          scan = false
        }.clipShape(.rect(cornerRadius: 22))
        Button("Enter manually") { scan = false }
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            Text(
              "Open Pocketdive in the Mac menu bar. Turn on Away access, then choose Pair iPhone. Scan once to connect over Wi-Fi or mobile data."
            )
            .foregroundStyle(.secondary)
            if DataScannerViewController.isSupported {
              Button {
                Task {
                  if await AVCaptureDevice.requestAccess(for: .video),
                    DataScannerViewController.isAvailable
                  {
                    scan = true
                  } else {
                    pair = false
                    link.alert = "Camera unavailable. Paste the invitation instead."
                  }
                }
              } label: {
                Label("Scan QR code", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity)
                  .padding().background(panel, in: .capsule)
              }
            }
            SecureField("Paste private invitation", text: $code).autocorrectionDisabled()
              .textInputAutocapitalization(.never).padding().background(
                panel, in: .rect(cornerRadius: 14))
            if let p = Peer(code) {
              Text(p.name + " · " + p.ip).font(.headline)
              Text("Only pair a computer you trust.").foregroundStyle(.secondary)
              Button {
                link.add(code)
                pair = false
              } label: {
                Text("Save computer").bold().frame(maxWidth: .infinity).padding().background(
                  ocean, in: .capsule
                ).foregroundStyle(ink)
              }
            } else if !code.isEmpty {
              Text("Use a private invitation here. For a browser QR, scan it with your iPhone camera and open Safari.").foregroundStyle(.orange)
            }
          }
        }.scrollBounceBehavior(.basedOnSize)
      }
    }.padding(24).padding(.top, 12).presentationDragIndicator(.visible)
  }
  var devices: some View {
    GeometryReader { proxy in
      let size = proxy.size
      let split = size.width >= 580 && size.width > size.height
      let layout = split ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
      // The status area on the Duo can reserve space on only one side.
      let half = (size.width + proxy.safeAreaInsets.trailing - proxy.safeAreaInsets.leading) / 2
      layout {
        cover(sideBySide: split, large: min(size.width, size.height) >= 520)
          .frame(width: split ? min(half, size.width - 300) : size.width,
                 height: split ? size.height : min(size.width * 0.62, size.height * 0.41))
        GeometryReader { pane in
          let padding: CGFloat = pane.size.width >= 380 ? 24 : 16
          ScrollView {
            computers(roomy: pane.size.width >= 375 && pane.size.height >= 440)
              .padding(.horizontal, padding).padding(.vertical, 22)
              .frame(minHeight: pane.size.height, alignment: split ? .center : .top)
          }.scrollBounceBehavior(.basedOnSize)
        }.ignoresSafeArea(edges: !split && size.height >= 580 ? .horizontal : [])
      }
    }
  }
  func cover(sideBySide: Bool, large: Bool) -> some View {
    ZStack(alignment: .bottomLeading) {
      PocketdiveSky(focusOnParachute: sideBySide)
        .padding(.bottom, sideBySide ? 34 : 0)
      LinearGradient(colors: [.clear, ink], startPoint: .center,
                     endPoint: UnitPoint(x: 0.5, y: sideBySide ? 0.9 : 1))
      VStack(alignment: .leading, spacing: 4) {
        Text("Pocketdive").font(.system(size: large ? 46 : 33, weight: .bold, design: .rounded))
          .lineLimit(1).minimumScaleFactor(0.7)
        Text("Skydive in your pocket.").font(large ? .title3 : .subheadline).fontWeight(.medium)
      }.foregroundStyle(.white).padding(large ? 32 : 20)
    }.background(ink).clipped()
      .ignoresSafeArea(edges: sideBySide ? [.leading, .vertical] : [.top, .horizontal])
  }
  func computers(roomy: Bool) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("Computers").font(.largeTitle.bold()).tracking(-1)
        Spacer()
        Button { settings = true } label: {
          Image(systemName: "gearshape").font(.title3).frame(width: 44, height: 44)
            .background(panel, in: Circle())
        }.accessibilityLabel("Settings")
      }
      if link.list.isEmpty {
        VStack(spacing: 20) {
          HStack(spacing: 6) {
            Monitor(i: 0)
            Monitor(i: 1)
          }.padding(.top, 8)
          Text("Connect your first computer").font(.title3.bold())
          Text("Pair once to see your Mac and talk to Skydive over Wi-Fi or 5G.")
            .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(
              .horizontal, 14)
        }.padding(.bottom, 20)
      }
      ForEach(link.list) { p in
        Button {
          link.connect(p)
        } label: {
          HStack(spacing: 14) {
            Monitor(i: p.os == "darwin" ? 0 : 1)
              .scaleEffect(roomy ? 1.3 : 1)
              .frame(width: roomy ? 130 : 100, height: roomy ? 92 : 72)
            VStack(alignment: .leading, spacing: 6) {
              Text(p.name).font(roomy ? .title3.bold() : .headline).lineLimit(2)
              Text(p.os == "darwin" ? "macOS" : "Windows").font(.subheadline).foregroundStyle(
                .secondary)
              if p.away {
                let state = statuses[p.id] ?? "Checking…"
                Label(state, systemImage: "circle.fill").font(.caption.bold())
                  .foregroundStyle(state == "Online" ? ocean : Color.secondary)
              } else {
                Text(p.ip).font(.caption.monospacedDigit()).foregroundStyle(ocean)
              }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").foregroundStyle(.secondary).font(
              .footnote.bold())
          }.padding(.horizontal, 16).frame(minHeight: roomy ? 150 : 112).background(
            panel, in: .rect(cornerRadius: 22))
        }.task(id: phase) {
          guard phase == .active, p.away else { return }
          while !Task.isCancelled {
            let state = await p.status()
            guard !Task.isCancelled else { return }
            statuses[p.id] = state
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
          }
        }.contextMenu {
          if p.away && p.os == "darwin" {
            Button("Pair a Mac Viewer", systemImage: "qrcode") { transfer = p }
          }
          Button("Forget computer", role: .destructive) { remove = p }
        }
      }
      Button {
        pair = true
      } label: {
        Label("Pair a computer", systemImage: "plus.circle").font(.headline).frame(
          maxWidth: .infinity
        ).padding().foregroundStyle(link.list.isEmpty ? ink : ocean)
          .background(link.list.isEmpty ? ocean : panel, in: .capsule)
      }
      Label("Encrypted · View and voice only", systemImage: "lock.fill")
        .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
    }
  }
  func session(_ p: Peer) -> some View {
    GeometryReader { proxy in
      let vertical = proxy.size.height > proxy.size.width
      let w = max(proxy.size.width, proxy.size.height)
      let h = min(proxy.size.width, proxy.size.height)
      ZStack {
        Color.black
        if let frame = link.image {
          RemoteCanvas(frame: frame, zoomRequest: zoomRequest).id(p.id)
        } else {
          ProgressView().tint(.white)
        }
        HStack {
          Button {
            link.close()
          } label: {
            Image(systemName: "xmark").font(.system(size: 18, weight: .semibold))
              .frame(width: 46, height: 46).background(.black.opacity(0.66), in: Circle())
              .overlay(Circle().stroke(.white.opacity(0.28)))
          }.accessibilityLabel("Close")
          Button { zoomRequest += 1 } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
              .font(.system(size: 17, weight: .semibold))
              .frame(width: 46, height: 46).background(.black.opacity(0.66), in: Circle())
              .overlay(Circle().stroke(.white.opacity(0.28)))
          }.accessibilityLabel("Toggle fit and fill").disabled(link.image == nil)
          Spacer()
          if p.away {
            VStack(spacing: 2) {
              Text(link.micState.isEmpty ? (link.route.isEmpty ? "Connecting…" : link.route + " · Mic off") : link.micState)
                .font(.subheadline.bold())
              if link.speaking {
                Text("Mic stays on in other apps").font(.caption).foregroundStyle(.white.opacity(0.76))
              }
            }.foregroundStyle(.white)
              .padding(.horizontal, 16).padding(.vertical, 9).background(.black.opacity(0.76), in: Capsule())
          }
          Spacer()
          Button {
            Task { await link.toggle() }
          } label: {
            Image(systemName: link.speaking ? "mic.fill" : "mic.slash.fill")
              .font(.system(size: 22, weight: .semibold))
              .foregroundStyle(link.speaking ? ink : Color.white)
              .frame(width: 56, height: 56)
              .background(link.speaking ? ocean : Color.black.opacity(0.72), in: Circle())
              .overlay(Circle().stroke(.white.opacity(0.42)))
          }.accessibilityLabel(link.speaking ? "Mute" : "Unmute")
            .keyboardShortcut(.space, modifiers: [.control, .option]).disabled(link.image == nil)
        }.padding(.horizontal, 28).padding(.bottom, 32).frame(
          maxHeight: .infinity, alignment: .bottom)
      }.frame(width: w, height: h).rotationEffect(.degrees(vertical ? 90 : 0))
        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
    }.ignoresSafeArea().statusBarHidden().persistentSystemOverlays(.hidden)
  }
}

// The scroll view never posts pointer or keyboard events to the host.
struct RemoteCanvas: UIViewRepresentable {
  let frame: UIImage
  let zoomRequest: Int
  func makeUIView(context: Context) -> DesktopScroll {
    let view = DesktopScroll()
    view.zoomRequest = zoomRequest
    return view
  }
  func updateUIView(_ view: DesktopScroll, context: Context) {
    view.display(frame)
    if view.zoomRequest != zoomRequest {
      view.zoomRequest = zoomRequest
      view.toggleZoom(at: CGPoint(x: view.picture.bounds.midX, y: view.picture.bounds.midY))
    }
  }
}
final class DesktopScroll: UIScrollView, UIScrollViewDelegate {
  let picture = UIImageView()
  var source = CGSize.zero
  var viewport = CGSize.zero
  var zoomRequest = 0
  override init(frame: CGRect) {
    super.init(frame: frame)
    delegate = self
    contentInsetAdjustmentBehavior = .never
    showsHorizontalScrollIndicator = false
    showsVerticalScrollIndicator = false
    bouncesZoom = true
    maximumZoomScale = 6
    minimumZoomScale = 1
    picture.contentMode = .scaleAspectFit
    addSubview(picture)
    let tap = UITapGestureRecognizer(target: self, action: #selector(fitOrFill(_:)))
    tap.numberOfTapsRequired = 2
    addGestureRecognizer(tap)
  }
  required init?(coder: NSCoder) { fatalError() }
  func display(_ image: UIImage) {
    picture.image = image
    if source != image.size {
      source = image.size
      viewport = .zero
      setNeedsLayout()
    }
  }
  override func layoutSubviews() {
    super.layoutSubviews()
    guard source.width > 0, source.height > 0, bounds.width > 0, bounds.height > 0,
      viewport != bounds.size
    else { return }
    viewport = bounds.size
    setZoomScale(1, animated: false)
    let ratio = min(bounds.width / source.width, bounds.height / source.height)
    picture.frame = CGRect(
      origin: .zero, size: CGSize(width: source.width * ratio, height: source.height * ratio))
    contentSize = picture.frame.size
    centerImage()
    contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
    // Fill the inner display for typical widescreen Macs. Avoid extreme cropping.
    if min(bounds.width, bounds.height) >= 540, fillScale > 1, fillScale <= 1.4 {
      setZoomScale(fillScale, animated: false)
      contentOffset = CGPoint(x: (contentSize.width - bounds.width) / 2,
                              y: (contentSize.height - bounds.height) / 2)
    }
  }
  private var fillScale: CGFloat {
    max(bounds.width / picture.bounds.width, bounds.height / picture.bounds.height)
  }
  func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
  func scrollViewDidZoom(_ scrollView: UIScrollView) { centerImage() }
  func centerImage() {
    let x = max(0, (bounds.width - picture.frame.width) / 2)
    let y = max(0, (bounds.height - picture.frame.height) / 2)
    contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
  }
  @objc func fitOrFill(_ tap: UITapGestureRecognizer) {
    toggleZoom(at: tap.location(in: picture))
  }
  func toggleZoom(at p: CGPoint) {
    if zoomScale > 1.01 {
      setZoomScale(1, animated: true)
      return
    }
    let scale = min(maximumZoomScale, fillScale < 1.05 ? 2 : fillScale)
    let w = bounds.width / scale
    let h = bounds.height / scale
    zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true)
  }
}

// A second viewer can pair without sending a reusable invitation through a clipboard or server.
private struct ViewerPairing: View {
  let peer: Peer
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @Environment(\.isSceneCaptured) private var captured
  @State private var code: UIImage?
  @State private var checking = false
  @State private var failed = false

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 18) {
          Text(peer.name).font(.title2.bold())
          if captured {
            Label("Stop screen sharing or recording to show the code.", systemImage: "eye.slash")
          } else if let code, phase == .active {
            Image(uiImage: code).interpolation(.none).resizable().scaledToFit()
              .frame(maxWidth: 340).padding(20).background(.white, in: .rect(cornerRadius: 22))
              .privacySensitive().accessibilityLabel("Private pairing code")
              .task {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                dismiss()
              }
            Text("Hold this code up to the camera on the Mac running Pocketdive Viewer.")
          } else {
            Image(systemName: "qrcode.viewfinder").font(.system(size: 52)).foregroundStyle(ocean)
            Text("Open Pocketdive Viewer on your other Mac and choose Scan QR Code.")
            Button("Show Private Code") { reveal() }
              .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
              .disabled(checking)
            if failed { Text("Couldn’t show the code. Unlock and try again.") }
          }
          Text("Keep this reusable code private. Anyone with it can see this computer and give Skydive instructions. Don’t save or share a screenshot.")
            .font(.footnote).foregroundStyle(.secondary)
        }.multilineTextAlignment(.center).frame(maxWidth: 420).padding(24).frame(maxWidth: .infinity)
      }
      .navigationTitle("Pair a Mac Viewer").navigationBarTitleDisplayMode(.inline)
      .toolbar { Button("Done") { dismiss() } }
      .onChange(of: phase) { if phase == .background { code = nil; dismiss() } }
      .onChange(of: captured) { if captured { code = nil } }
    }
  }

  private func reveal() {
    checking = true
    failed = false
    Task { @MainActor in
      defer { checking = false }
      let verified = try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication,
        localizedReason: "Show a reusable Pocketdive pairing code for this computer.")
      guard verified == true, !captured, phase != .background,
            let bitmap = peer.pairingCode() else { failed = true; return }
      code = UIImage(cgImage: bitmap)
    }
  }
}
