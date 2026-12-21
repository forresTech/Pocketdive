// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if os(iOS)
import ActivityKit
import AVFoundation
import Speech
import SwiftUI

struct QuickSettings: View {
  let peers: [Peer]
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @AppStorage("quickMac") private var selection = ""
  @AppStorage("quickAskEachTime") private var askEachTime = false
  @AppStorage("quickResult") private var lastResult = ""
  @ObservedObject private var recorder = QuickRecorder.shared
  @State private var permission = QuickRecorder.authorized
  @State private var denied = false

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Toggle("Ask Every Time", isOn: $askEachTime).disabled(recorder.active)
          if peers.isEmpty { Text("Pair a Mac with Away access first.") }
          ForEach(peers) { peer in
            Button {
              selection = peer.id.base64EncodedString()
            } label: {
              HStack {
                Label(peer.name, systemImage: "desktopcomputer").foregroundStyle(.primary)
                Spacer()
                if selection == peer.id.base64EncodedString() {
                  Image(systemName: "checkmark").foregroundStyle(ocean)
                }
              }
            }.disabled(recorder.active)
          }
        } header: { Text("Default Mac") } footer: {
          Text(askEachTime
            ? "Pick a Mac in the Live Activity while speaking or within 15 seconds after you finish. Your default stays saved."
            : "Tap another Mac in the Live Activity while speaking to change the destination for one task. Your default stays saved.")
        }
        Section {
          if !permission {
            Button(denied ? "Open iPhone Settings" : "Allow microphone and speech recognition") {
              if denied {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
              } else {
                Task {
                  _ = await AVAudioApplication.requestRecordPermission()
                  _ = await withCheckedContinuation { continuation in
                    SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
                  }
                  permission = QuickRecorder.authorized
                  denied = !permission
                }
              }
            }
          } else {
            Label("Microphone and speech allowed", systemImage: "checkmark.circle")
            if let route = recorder.route, let id = recorder.activityID,
               recorder.recording || recorder.choosing {
              if route.macs.count > 1 || recorder.choosing {
                ForEach(route.macs.indices, id: \.self) { index in
                  Button {
                    Task { await recorder.choose(index, for: id) }
                  } label: {
                    HStack {
                      Text(route.names[index])
                      Spacer()
                      if route.selected == index { Image(systemName: "checkmark") }
                      if recorder.choosing { Image(systemName: "arrow.up.circle.fill") }
                    }
                  }
                }
              }
              if recorder.recording {
                Button(route.selected == nil ? "Finish recording" : "Send now") { recorder.finishRecording() }
              }
              Button("Cancel", role: .destructive) { recorder.cancel() }
            } else {
              Button("Start Quick Task", systemImage: "waveform") {
                Task { _ = await recorder.start() }
              }.disabled(recorder.active || peers.isEmpty ||
                (!askEachTime && !peers.contains { $0.id.base64EncodedString() == selection }))
            }
          }
          if !lastResult.isEmpty { Text(lastResult).font(.subheadline).foregroundStyle(.secondary) }
        } header: { Text("Quick Task") } footer: {
          Text("Speak, then pause for two seconds to finish. A selected Mac receives the task automatically. Tap Cancel to discard. Transcription stays on this iPhone until the text is sent encrypted to your Mac. The Mac speaks your task to Skydive and adds “Once you’re done, please close yourself.”")
        }
        Section("Add a control") {
          Text("In Control Centre, tap +, then Add a Control. Search for Pocketdive and choose Quick Task.")
          Text("On the Lock Screen, touch and hold, tap Customise, then replace the torch or camera with Quick Task. Keep Live Activities enabled.")
        }
      }.navigationTitle("Settings")
        .toolbar { Button("Done") { dismiss() } }
        .onChange(of: phase) { if phase == .active { permission = QuickRecorder.authorized } }
    }
  }
}

// A selection is valid only for this task's snapshot, even if the paired list changes.
struct QuickRoute {
  let macs: [Peer]
  let names: [String]
  var selected: Int?

  init?(peers: [Peer], defaultID: String?, ask: Bool) {
    let eligible = peers.filter { $0.away && $0.os == "darwin" }
    guard !eligible.isEmpty else { return nil }
    let saved = eligible.firstIndex { $0.id.base64EncodedString() == defaultID }
    guard ask || saved != nil else { return nil }
    macs = eligible
    selected = ask ? nil : saved
    let labels = eligible.map { String($0.name.prefix(40)) }
    names = labels.enumerated().map { index, name in
      labels.firstIndex(of: name) == labels.lastIndex(of: name) ? name : "\(name) (\(index + 1))"
    }
  }
}

@MainActor final class QuickRecorder: ObservableObject {
  static let shared = QuickRecorder()
  static var authorized: Bool {
    AVAudioApplication.shared.recordPermission == .granted && SFSpeechRecognizer.authorizationStatus() == .authorized
  }
  @Published private(set) var active = false
  @Published private(set) var recording = false
  weak var viewer: Link?
  private var activity: Activity<QuickActivity>?
  private var audioActive = false
  private var engine: AVAudioEngine?
  private var recognition: SFSpeechRecognitionTask?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var timer: Task<Void, Never>?
  @Published private(set) var route: QuickRoute?
  @Published private var choiceDeadline: Date?
  var choosing: Bool { choiceDeadline != nil }
  var activityID: String? { activity?.id }
  private var finalizing = false
  private var text = ""
  private var changed = Date()
  private var background = UIBackgroundTaskIdentifier.invalid
  private var interruption: NSObjectProtocol?

  @discardableResult private func note(_ message: String) -> String {
    UserDefaults.standard.set(message, forKey: "quickResult")
    return message
  }

  // Keep only stage names and system error codes locally. Never store the task or pairing data.
  private func trace(_ event: String) {
    let defaults = UserDefaults.standard
    var events = defaults.stringArray(forKey: "quickDiagnostics") ?? []
    events.append(event)
    defaults.set(Array(events.suffix(15)), forKey: "quickDiagnostics")
  }

  func start(fromControl: Bool = false) async -> String {
    guard !active else { return "A Quick Task is already in progress." }
    guard viewer?.selected == nil else { return note("Disconnect the live viewer first.") }
    guard Self.authorized else { return note("Allow speech and microphone access in Pocketdive Settings.") }
    guard ActivityAuthorizationInfo().areActivitiesEnabled else { return note("Enable Live Activities for Pocketdive.") }
    let defaults = UserDefaults.standard
    guard let peers = try? Vault.read(),
          let destinations = QuickRoute(peers: peers, defaultID: defaults.string(forKey: "quickMac"),
                                        ask: defaults.bool(forKey: "quickAskEachTime"))
    else { return note("Unlock Pocketdive and choose a Mac in Settings.") }
    guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition, recognizer.isAvailable
    else { return note("On-device dictation is unavailable for this language.") }
    active = true
    route = destinations
    text = ""
    trace(fromControl ? "Control" : "App")
    var stage = "Live Activity"
    do {
      let state = QuickActivity.ContentState(message: "Starting…", recording: false)
      let live = try Activity.request(attributes: QuickActivity(macs: destinations.names),
        content: .init(state: state, staleDate: Date().addingTimeInterval(34)), pushType: nil)
      activity = live
      let liveID = live.id
      let audio = AVAudioSession.sharedInstance()
      stage = "Audio setup"
      // A background control cannot take exclusive audio focus from another app.
      try audio.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .allowBluetoothHFP])
      // iOS may still be handing off the microphone as the Live Activity appears.
      let delays = [150, 350, 650]
      var attempt = 0
      let req: SFSpeechAudioBufferRecognitionRequest
      while true {
        guard activity?.id == liveID else { return "Cancelled." }
        guard live.activityState != .dismissed && live.activityState != .ended else {
          end("Live Activity ended. Nothing sent.")
          return "Live Activity ended."
        }
        do {
          stage = "Live Activity"
          guard live.activityState == .active else { throw CocoaError(.featureUnsupported) }
          stage = "Microphone activation"
          try audio.setActive(true)
          audioActive = true
          stage = "Microphone input"
          let input = AVAudioEngine()
          let source = input.inputNode
          let format = source.outputFormat(forBus: 0)
          guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
          let stream = SFSpeechAudioBufferRecognitionRequest()
          stream.requiresOnDeviceRecognition = true
          stream.shouldReportPartialResults = true
          request = stream
          source.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in stream.append(buffer) }
          engine = input
          stage = "Recording"
          try input.start()
          req = stream
          break
        } catch {
          guard fromControl, attempt < delays.count, Self.authorized else { throw error }
          trace("Retry \(stage) \((error as NSError).code)")
          stopAudio()
          try await Task.sleep(for: .milliseconds(delays[attempt]))
          attempt += 1
        }
      }
      trace("Listening")
      recording = true
      let started = Date()
      changed = started
      recognition = recognizer.recognitionTask(with: req) { [weak self] result, error in
        let words = result?.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
        let final = result?.isFinal == true
        Task { @MainActor in
          guard let self, self.activity?.id == liveID, self.route != nil, !self.choosing else { return }
          if let words, !words.isEmpty, self.text != words {
            self.text = words
            self.changed = Date()
          }
          if let error {
            self.trace("Dictation \((error as NSError).code)")
            self.end("Dictation failed. Nothing sent.")
          } else if final { self.submit() }
        }
      }
      interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
        object: nil, queue: .main) { [weak self] _ in
          Task { @MainActor in
            if self?.activity?.id == liveID && self?.recording == true { self?.cancel() }
          }
        }
      timer = Task {
        while recording && activity?.id == liveID {
          do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
          let elapsed = Date().timeIntervalSince(started)
          if live.activityState != .active { cancel(); return }
          if text.isEmpty && elapsed > 7 { end("No speech detected."); return }
          if !text.isEmpty && Date().timeIntervalSince(changed) >= 2 { finishRecording(); return }
          if elapsed > 30 { end("Task too long. Try a shorter request."); return }
        }
      }
      note("Listening…")
      await showRecording(live)
      return "Listening…"
    } catch {
      let failure = error as NSError
      trace("\(stage) \(failure.domain) \(failure.code)")
      let message = "\(stage) failed (\(failure.code)). Nothing sent."
      end(message)
      return message
    }
  }

  private func showRecording(_ live: Activity<QuickActivity>) async {
    let state = QuickActivity.ContentState(message: "Listening…", recording: true, selected: route?.selected)
    await live.update(.init(state: state, staleDate: live.content.staleDate))
  }

  func choose(_ index: Int, for id: String) async {
    guard let live = activity, live.id == id, live.activityState == .active,
          route?.macs.indices.contains(index) == true else { return }
    if let deadline = choiceDeadline {
      guard Date() < deadline else { end("Choice expired. Nothing sent."); return }
      route?.selected = index
      submit()
    } else if recording || finalizing {
      route?.selected = index
      changed = Date()
      await showRecording(live)
    }
  }

  private func stopAudio() {
    if let interruption { NotificationCenter.default.removeObserver(interruption) }
    interruption = nil
    timer?.cancel()
    timer = nil
    recording = false
    if let engine {
      engine.stop()
      engine.inputNode.removeTap(onBus: 0)
      self.engine = nil
    }
    request?.endAudio()
    request = nil
    if audioActive {
      audioActive = false
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  private func keepAlive() {
    guard background == .invalid else { return }
    let id = activityID
    background = UIApplication.shared.beginBackgroundTask(withName: "Deliver Quick Task") {
      Task { @MainActor in
        guard self.activityID == id else { return }
        self.end(self.route != nil ? "Task expired. Nothing sent." : "Delivery unconfirmed. Check your Mac.")
      }
    }
  }

  func finishRecording() {
    guard recording else { return }
    finalizing = true
    keepAlive()
    stopAudio()
    timer = Task {
      do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
      submit()
    }
  }
  func cancel() {
    if route != nil { end("Cancelled. Nothing sent.") }
  }
  private func submit() {
    guard let destinations = route, let live = activity else { return }
    finalizing = false
    guard live.activityState == .active else { cancel(); return }
    guard !text.isEmpty, text.utf8.count <= 1024 else {
      end(text.isEmpty ? "No speech detected." : "Task too long. Nothing sent.")
      return
    }
    keepAlive()
    stopAudio()
    recognition?.cancel()
    recognition = nil
    guard let index = destinations.selected else {
      let deadline = Date().addingTimeInterval(15)
      choiceDeadline = deadline
      note("Choose a Mac to send")
      timer = Task {
        let state = QuickActivity.ContentState(message: "Send to…", recording: false, choosing: true)
        await live.update(.init(state: state, staleDate: deadline))
        while !Task.isCancelled && activityID == live.id && choosing {
          if live.activityState != .active || Date() >= deadline { end("Choice expired. Nothing sent."); return }
          do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        }
      }
      return
    }
    let peer = destinations.macs[index]
    route = nil
    choiceDeadline = nil
    let words = text
    text = ""
    note("Sending to Mac…")
    timer = Task {
      await live.update(.init(state: .init(message: "Sending…", recording: false, selected: index),
                              staleDate: Date().addingTimeInterval(20)))
      guard !Task.isCancelled else { return }
      let result = await QuickDelivery.send(words, to: peer)
      guard !Task.isCancelled else { return }
      end(result, selected: index)
    }
  }

  private func end(_ message: String, selected: Int? = nil) {
    guard active else { return }
    finalizing = false
    route = nil
    choiceDeadline = nil
    stopAudio()
    recognition?.cancel()
    recognition = nil
    text = ""
    note(message)
    let live = activity
    activity = nil
    let token = background
    background = .invalid
    active = false
    Task {
      await live?.end(.init(state: .init(message: message, recording: false, selected: selected), staleDate: nil),
                      dismissalPolicy: .after(Date().addingTimeInterval(6)))
      if token != .invalid { UIApplication.shared.endBackgroundTask(token) }
    }
  }
}

#endif

enum QuickDelivery {
  static func send(_ text: String, to peer: Peer) async -> String {
    let port = PocketConnect(peer.ip, peer.secret)
    guard port > 0 else { return "Couldn’t connect to Mac." }
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForResource = 18
    config.urlCredentialStorage = nil
    let session = URLSession(configuration: config, delegate: Pin(peer.pin), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: URL(string: "https://127.0.0.1:\(port)/quick")!)
    request.httpMethod = "POST"
    request.setValue("Bearer " + peer.secret, forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    // Let the phone close after reading the receipt. Early host teardown can
    // discard buffered response bytes on the direct data channel.
    request.httpBody = try? JSONSerialization.data(withJSONObject: [
      "text": text, "id": UUID().uuidString, "expires": Int(Date().timeIntervalSince1970) + 30
    ])
    do {
      let (_, reply) = try await session.data(for: request)
      switch (reply as? HTTPURLResponse)?.statusCode {
      case 202: return "Delivered to Mac"
      case 409: return "Mac busy. Nothing sent."
      case 404: return "Update Pocketdive on your Mac."
      case 504: return "Delivery unconfirmed. Check your Mac."
      case 503: return "Check Skydive and Mac voice setup."
      default: return "Mac declined this task."
      }
    } catch { return "Delivery unconfirmed. Check your Mac." }
  }
}
