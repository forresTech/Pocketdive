// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import LocalAuthentication
import SwiftUI

private let ink = Color(red: 0.05, green: 0.098, blue: 0.17)
private let ocean = Color(red: 0.32, green: 0.68, blue: 1)

@main struct PocketdiveViewer: App {
  var body: some Scene {
    Window("Pocketdive Viewer", id: "viewer") {
      Viewer().frame(minWidth: 740, minHeight: 460)
        .preferredColorScheme(.dark).tint(ocean)
    }.defaultSize(width: 960, height: 610)
      .windowStyle(.hiddenTitleBar)
      .commands { CommandGroup(replacing: .newItem) {} }
  }
}

private struct Viewer: View {
  @StateObject private var link = Link()
  @State private var unlocked = false
  @State private var context: LAContext?
  @State private var pair = false
  @State private var forget: Peer?
  @State private var quick: Peer?
  @State private var sending = false
  @State private var result = ""
  @State private var zoom = 1.0
  private let workspace = NSWorkspace.shared.notificationCenter

  var body: some View {
    ZStack {
      ink.ignoresSafeArea()
      if unlocked, let peer = link.selected {
        desktop(peer)
      } else {
        HStack(spacing: 0) {
          artwork.frame(maxWidth: 370)
          VStack(alignment: .leading, spacing: 20) {
            HStack {
              Label("Pocketdive Viewer", systemImage: "macwindow").foregroundStyle(ocean)
              Spacer()
              if unlocked {
                Button("Lock", systemImage: "lock", action: lock).buttonStyle(.plain)
              }
            }.font(.headline)
            Spacer(minLength: 0)
            if unlocked {
              computers
            } else {
              Text("Your Macs").font(.largeTitle.bold())
              Text("Unlock to view your computers, talk to Skydive and send Quick Tasks.")
                .foregroundStyle(.secondary).font(.title3)
              Button("Unlock Viewer", systemImage: "lock.open", action: unlock)
                .buttonStyle(.borderedProminent).controlSize(.large)
                .keyboardShortcut(.defaultAction).disabled(context != nil)
            }
            Spacer(minLength: 0)
            Label("Only Skydive can act on your instructions. Mouse and keyboard stay local.",
                  systemImage: "hand.raised").foregroundStyle(.secondary).font(.callout)
          }.padding(36).frame(minWidth: 410, maxWidth: .infinity)
        }
      }
    }
    .onAppear { NSApp.activate(); unlock() }
    .onDisappear(perform: lock)
    .onReceive(workspace.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in lock() }
    .onReceive(workspace.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in lock() }
    .onReceive(workspace.publisher(for: NSWorkspace.willSleepNotification)) { _ in lock() }
    .onReceive(DistributedNotificationCenter.default().publisher(for: .init("com.apple.screenIsLocked"))) { _ in lock() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in lock() }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { _ in lock() }
    .sheet(isPresented: $pair) {
      PairComputer { peer in
        guard unlocked else { return }
        link.save(link.list.filter { $0.id != peer.id } + [peer])
        pair = false
      }
    }
    .sheet(item: $quick) { peer in
      QuickMessage(peer: peer) { text in
        guard unlocked, !sending, link.selected == nil else { return }
        quick = nil
        sending = true
        result = "Sending to \(peer.name)…"
        Task {
          let reply = await QuickDelivery.send(text, to: peer)
          sending = false
          if unlocked { result = reply }
        }
      }
    }
    .alert("Pocketdive Viewer", isPresented: Binding(get: { !link.alert.isEmpty },
      set: { if !$0 { link.alert = "" } })) {
      Button("OK") { link.alert = "" }
    } message: { Text(link.alert) }
    .confirmationDialog("Forget this computer?", isPresented: Binding(get: { forget != nil },
      set: { if !$0 { forget = nil } }), presenting: forget) { peer in
      Button("Forget \(peer.name)", role: .destructive) { link.save(link.list.filter { $0.id != peer.id }) }
    }
  }

  private var artwork: some View {
    GeometryReader { size in
      if let path = Bundle.main.path(forResource: "sky", ofType: "webp"), let image = NSImage(contentsOfFile: path) {
        let width = max(size.size.width, size.size.height * image.size.width / image.size.height)
        Image(nsImage: image).resizable().scaledToFill()
          .frame(width: width, height: size.size.height)
          .offset(x: -min(width - size.size.width, max(0, width * 0.73 - size.size.width / 2)))
          .frame(width: size.size.width, alignment: .leading).clipped()
      }
    }.ignoresSafeArea()
  }

  @ViewBuilder private var computers: some View {
    if link.list.isEmpty {
      Text("Pair your first Mac").font(.largeTitle.bold())
      Text("On your iPhone, press and hold the computer in Pocketdive. Choose Pair a Mac Viewer, then Show Private Code.")
        .font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    } else {
      Text("Computers").font(.largeTitle.bold())
      ScrollView {
        ForEach(link.list) { peer in
          ComputerRow(peer: peer, connect: {
            zoom = 1
            result = ""
            link.connect(peer)
          }, message: { quick = peer }, forget: { forget = peer }).disabled(sending)
        }
      }.frame(maxHeight: 280)
    }
    if !result.isEmpty { Text(result).foregroundStyle(ocean) }
    Button("Pair a Computer", systemImage: "qrcode.viewfinder") { pair = true }
      .buttonStyle(.borderedProminent).controlSize(.large)
  }

  private func desktop(_ peer: Peer) -> some View {
    VStack(spacing: 0) {
      HStack(spacing: 14) {
        Text(peer.name).font(.headline).lineLimit(1)
        if !link.route.isEmpty {
          Label(link.route, systemImage: link.route == "Direct" ? "bolt.fill" : "arrow.triangle.branch")
            .foregroundStyle(ocean).font(.caption.bold())
        }
        Spacer()
        Button("Zoom out", systemImage: "minus.magnifyingglass") { zoom = max(1, zoom - 0.5) }
          .labelStyle(.iconOnly).disabled(zoom == 1)
        Button(zoom == 1 ? "Fit" : "\(Int(zoom * 100))%") { zoom = 1 }
        Button("Zoom in", systemImage: "plus.magnifyingglass") { zoom = min(6, zoom + 0.5) }
          .labelStyle(.iconOnly).disabled(zoom == 6)
      }.padding(.horizontal, 20).padding(.vertical, 12)
      GeometryReader { box in
        if let image = link.image {
          let scale = min(box.size.width / image.size.width, box.size.height / image.size.height) * zoom
          ScrollView([.horizontal, .vertical]) {
            Image(nsImage: image).resizable()
              .frame(width: image.size.width * scale, height: image.size.height * scale)
              .frame(minWidth: box.size.width, minHeight: box.size.height)
          }.onTapGesture(count: 2) { zoom = zoom == 1 ? 2 : 1 }
        } else {
          ProgressView("Connecting…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }.background(.black)
      HStack(spacing: 16) {
        Button(link.speaking ? "Mute" : "Talk to Skydive",
               systemImage: link.speaking ? "mic.slash.fill" : "mic.fill") {
          Task { await link.toggle() }
        }.buttonStyle(.borderedProminent).disabled(link.image == nil)
        Text(link.micState.isEmpty ? "Mic off" : link.micState).foregroundStyle(.secondary)
        Spacer()
        Button("Disconnect", systemImage: "xmark.circle") { link.close() }
      }.controlSize(.large).padding(16)
    }.padding(.top, 20)
  }

  private func lock() {
    context?.invalidate()
    context = nil
    unlocked = false
    pair = false
    quick = nil
    forget = nil
    result = ""
    link.alert = ""
    link.close()
    link.list = []
  }

  private func unlock() {
    guard !unlocked, context == nil else { return }
    let attempt = LAContext()
    context = attempt
    Task { @MainActor in
      let success = try? await attempt.evaluatePolicy(.deviceOwnerAuthentication,
        localizedReason: "Unlock Pocketdive Viewer to access your paired computers.")
      guard context === attempt else { return }
      context = nil
      if success == true {
        link.unlockViewer()
        unlocked = true
      }
    }
  }
}

private struct ComputerRow: View {
  let peer: Peer
  let connect: () -> Void
  let message: () -> Void
  let forget: () -> Void
  @State private var status = "Checking…"

  var body: some View {
    HStack(spacing: 12) {
      Button(action: connect) {
        HStack(spacing: 14) {
          Image(systemName: "desktopcomputer").font(.title).foregroundStyle(ocean)
          VStack(alignment: .leading, spacing: 4) {
            Text(peer.name).font(.headline).lineLimit(2)
            Text(status).foregroundStyle(status == "Online" ? ocean : Color.secondary)
          }
          Spacer()
        }.contentShape(Rectangle())
      }.buttonStyle(.plain)
      if peer.away && peer.os == "darwin" {
        Button("Quick Task", systemImage: "waveform", action: message)
      }
      Button("View", action: connect).buttonStyle(.borderedProminent)
    }.padding(14).background(.white.opacity(0.07), in: .rect(cornerRadius: 16))
      .contextMenu { Button("Forget Computer", role: .destructive, action: forget) }
      .task(id: peer.id) {
        while !Task.isCancelled {
          status = await peer.status()
          if !peer.away { return }
          do { try await Task.sleep(for: .seconds(15)) } catch { return }
        }
      }
  }
}

private struct QuickMessage: View {
  let peer: Peer
  let send: (String) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var text = ""
  @FocusState private var focused: Bool
  private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Quick Task").font(.title.bold())
      Text("Send to \(peer.name)").font(.headline)
      TextEditor(text: $text).focused($focused).font(.body).padding(8)
        .frame(height: 108).background(.background, in: .rect(cornerRadius: 10))
      Text("Type or dictate a task. The receiving Mac speaks it to Skydive and adds “Once you’re done, please close yourself.”")
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack {
        if words.utf8.count > 1024 { Text("Please shorten the task.").foregroundStyle(.orange) }
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Send Task") { send(words) }.keyboardShortcut(.defaultAction)
          .disabled(words.isEmpty || words.utf8.count > 1024)
      }
    }.padding(24).frame(width: 460).onAppear { focused = true }
  }
}
