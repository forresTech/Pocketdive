// SPDX-License-Identifier: GPL-3.0-only
import AppKit

struct QuickRequest: Decodable {
  let id: String
  let expires: Int
  let text: String

  var spoken: String {
    // Keep the request and closing instruction in a single utterance. Do not
    // let speech synthesis markup or newlines split it into multiple turns.
    let plain = text.replacingOccurrences(of: "[", with: " ").replacingOccurrences(of: "]", with: " ")
      .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    let pause = plain.last?.isPunctuation == true ? " " : ". "
    return plain + pause + "Once you’re done, please close yourself."
  }
}

@MainActor final class QuickSpeech {
  let request: QuickRequest
  let speaker = Process()
  var work: Task<Void, Never>?
  var finishing = false
  var launched: NSRunningApplication?
  var observedTask = false
  let wasClosed = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.sky.dive").isEmpty
  init(_ request: QuickRequest) { self.request = request }

  func speak(on device: UInt32) throws {
    // No shell or clipboard. Keep the transcript out of arguments and logs.
    let pipe = Pipe()
    speaker.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    speaker.arguments = ["-a", String(device), "-r", "178", "-f", "-"]
    speaker.standardInput = pipe
    speaker.standardOutput = FileHandle.nullDevice
    speaker.standardError = FileHandle.nullDevice
    try speaker.run()
    defer { try? pipe.fileHandleForWriting.close() }
    try pipe.fileHandleForWriting.write(contentsOf: Data(request.spoken.utf8))
  }
}

@MainActor extension Model {
  private func reply(_ id: String, _ status: String) {
    try? input?.fileHandleForWriting.write(contentsOf: Data("quick \(id) \(status)\n".utf8))
  }

  func receiveQuick(_ encoded: String) {
    guard !testMode, away, running, let data = Data(base64Encoded: encoded),
          let request = try? JSONDecoder().decode(QuickRequest.self, from: data),
          UUID(uuidString: request.id) != nil else { return }
    guard !connected, !voice, quick == nil, !listening.stopping, !listening.managed,
          automatic, autoListen, AXIsProcessTrusted(), Inputs.cable != nil,
          request.expires > Int(Date().timeIntervalSince1970),
          listening.taskRunning() != true, (listening.button() ?? listening.voiceMenu())?.0 != .stop,
          Inputs.activate() else {
      reply(request.id, "declined")
      notice = "Quick Task unavailable. Check Skydive and voice settings."
      return
    }
    closeWatch?.cancel()
    let job = QuickSpeech(request)
    quick = job
    notice = "Quick Task · Starting Skydive…"
    reply(request.id, "accepted")
    job.work = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(24)) } catch { return }
      if self?.quick === job { self?.stopQuick("Skydive didn’t confirm listening.") }
    }
    listening.start(remote: true, launchIfNeeded: true)
  }

  func speakQuick(_ job: QuickSpeech) {
    guard !job.finishing else { return }
    job.work?.cancel()
    if job.wasClosed {
      job.launched = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.sky.dive").first
    }
    job.work = Task { [weak self] in
      guard let self else { return }
      do {
        try await Task.sleep(for: .milliseconds(450))
        guard quick === job, let cable = Inputs.cable, Inputs.current == cable,
              !Task.isCancelled else { stopQuick("Quick Task audio unavailable."); return }
        notice = "Quick Task · Speaking to Skydive…"
        try job.speak(on: cable)
        let deadline = Date().addingTimeInterval(60)
        while job.speaker.isRunning {
          try await Task.sleep(for: .milliseconds(250))
          guard Date() < deadline, Inputs.current == cable else {
            stopQuick("Quick Task audio interrupted.")
            return
          }
          if job.launched != nil && listening.taskRunning() == true { job.observedTask = true }
        }
        guard job.speaker.terminationStatus == 0 else { stopQuick("Speech playback failed."); return }
        try await Task.sleep(for: .milliseconds(1500))
        stopQuick(nil)
      } catch {
        if !Task.isCancelled { stopQuick("Couldn’t speak the Quick Task.") }
      }
    }
  }

  func stopQuick(_ error: String?) {
    guard let job = quick, !job.finishing else { return }
    job.finishing = true
    job.work?.cancel()
    if job.speaker.isRunning { job.speaker.terminate() }
    listening.finish(force: true) { [weak self] muted in
      guard let self, quick === job else { return }
      if muted { Inputs.restore() }
      notice = muted ? (error ?? "") : "Quick Task ended. Check Skydive’s microphone."
      reply(job.request.id, "done")
      quick = nil
      if muted, error == nil, let app = job.launched {
        watchForCompletion(app, observed: job.observedTask)
      }
    }
  }

  // Only close an instance that Quick Task launched. A missing control,
  // silence or a timeout isn't evidence that Skydive has finished working.
  private func watchForCompletion(_ app: NSRunningApplication, observed: Bool) {
    closeWatch?.cancel()
    closeWatch = Task { [weak self] in
      var working = observed
      var idle = 0
      for _ in 0..<900 {
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
        guard let self, !app.isTerminated, !connected, !voice, quick == nil,
              !listening.managed, running else { return }
        let state = listening.taskRunning()
        if state == true { working = true }
        let muted = (listening.button() ?? listening.voiceMenu())?.0 == .start
        idle = working && state == false && muted ? idle + 1 : 0
        if idle >= 3 { app.terminate(); return }
      }
    }
  }
}
