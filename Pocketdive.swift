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
            Label("Microphone is on", systemImage: "mic.fill").foregroundStyle(.mint)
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
  var body: some View {
    GeometryReader { proxy in
      if let sky {
        Image(uiImage: sky).resizable().scaledToFill()
          .frame(width: proxy.size.width, height: proxy.size.height).clipped()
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
  @State var pair = false
  @State var scan = false
  @State var code = ""
  @State var remove: Peer?
  @Environment(\.scenePhase) var phase
  var body: some View {
    ZStack {
      ink.ignoresSafeArea()
      if let p = link.selected { session(p) } else { devices }
      if phase != .active { ink.ignoresSafeArea() }
    }.buttonStyle(.plain).tint(ocean)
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
        Spacer()
      }
    }.padding(24).padding(.top, 12).presentationDragIndicator(.visible)
  }
  var devices: some View {
    VStack(alignment: .leading, spacing: 0) {
      ZStack(alignment: .leading) {
        PocketdiveSky()
        LinearGradient(colors: [ink.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
        VStack(alignment: .leading, spacing: 5) {
          Text("Pocketdive").font(.system(size: 27, weight: .bold, design: .rounded))
          Text("Skydive in your pocket.").font(.footnote.weight(.medium))
        }.foregroundStyle(.white).padding(18)
      }.aspectRatio(2, contentMode: .fit).clipShape(.rect(cornerRadius: 22))
      HStack {
        Text("Computers").font(.title.bold()).tracking(-1)
        Spacer()
        Button { pair = true } label: {
          Image(systemName: "plus").bold().frame(width: 44, height: 44).background(panel, in: .circle)
        }.accessibilityLabel("Pair computer")
      }.padding(.top, 20)
      Text(
        link.list.isEmpty
          ? "No paired computers" : String(link.list.count) + " paired · Tap to connect"
      ).font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 12)
      ScrollView {
        VStack(spacing: 14) {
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
                VStack(alignment: .leading, spacing: 6) {
                  Text(p.name).font(.headline).lineLimit(2)
                  Text(p.os == "darwin" ? "macOS" : "Windows").font(.subheadline).foregroundStyle(
                    .secondary)
                  if p.away {
                    let state = statuses[p.id] ?? "Checking…"
                    Label(state, systemImage: "circle.fill").font(.caption.bold())
                      .foregroundStyle(state == "Online" ? Color.mint : ocean)
                  } else {
                    Text(p.ip).font(.caption.monospacedDigit()).foregroundStyle(ocean)
                  }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(.secondary).font(
                  .footnote.bold())
              }.padding(.horizontal, 16).frame(minHeight: 119).background(
                panel, in: .rect(cornerRadius: 22))
            }.task(id: phase) {
              guard phase == .active, p.away else { return }
              while !Task.isCancelled {
                let state = await p.status()
                guard !Task.isCancelled else { return }
                statuses[p.id] = state
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
              }
            }.contextMenu { Button("Forget computer", role: .destructive) { remove = p } }
          }
          Button {
            pair = true
          } label: {
            Label("Pair a computer", systemImage: "plus.circle").font(.headline).frame(
              maxWidth: .infinity
            ).padding().foregroundStyle(ink).background(ocean, in: .capsule)
          }
        }.padding(.top, 12)
      }
      Label("Encrypted · View and voice only", systemImage: "lock.fill").font(.footnote).foregroundStyle(
        .secondary
      ).frame(maxWidth: .infinity).padding()
    }.padding(.horizontal, 20).padding(.top, 10)
  }
  func session(_ p: Peer) -> some View {
    GeometryReader { proxy in
      let vertical = proxy.size.height > proxy.size.width
      let w = max(proxy.size.width, proxy.size.height)
      let h = min(proxy.size.width, proxy.size.height)
      ZStack {
        Color.black
        if let frame = link.image {
          RemoteCanvas(frame: frame).id(p.id)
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
          Spacer()
          if p.away {
            VStack(spacing: 2) {
              Text(link.micState.isEmpty ? (link.route.isEmpty ? "Connecting…" : link.route + " · Mic off") : link.micState)
                .font(.subheadline.bold())
              if link.speaking {
                Text("Mic stays on in other apps").font(.caption)
              }
            }.foregroundStyle(link.speaking ? Color.mint : .white)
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
              .background(link.speaking ? Color.mint : Color.black.opacity(0.72), in: Circle())
              .overlay(Circle().stroke(link.speaking ? Color.mint : .white.opacity(0.42)))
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
  func makeUIView(context: Context) -> DesktopScroll { DesktopScroll() }
  func updateUIView(_ view: DesktopScroll, context: Context) { view.display(frame) }
}
final class DesktopScroll: UIScrollView, UIScrollViewDelegate {
  let picture = UIImageView()
  var source = CGSize.zero
  var viewport = CGSize.zero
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
  }
  func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
  func scrollViewDidZoom(_ scrollView: UIScrollView) { centerImage() }
  func centerImage() {
    let x = max(0, (bounds.width - picture.frame.width) / 2)
    let y = max(0, (bounds.height - picture.frame.height) / 2)
    contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
  }
  @objc func fitOrFill(_ tap: UITapGestureRecognizer) {
    if zoomScale > 1.01 {
      setZoomScale(1, animated: true)
      return
    }
    let p = tap.location(in: picture)
    let fill = max(bounds.width / picture.bounds.width, bounds.height / picture.bounds.height)
    let scale = min(maximumZoomScale, fill < 1.05 ? 2 : fill)
    let w = bounds.width / scale
    let h = bounds.height / scale
    zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true)
  }
}
