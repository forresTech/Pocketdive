// SPDX-License-Identifier: GPL-3.0-only
import ActivityKit
import AppIntents

struct QuickActivity: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    let message: String
    let recording: Bool
  }
}

// Both system intents run in Pocketdive's process. The extension has no Keychain access.
struct QuickTaskIntent: AudioRecordingIntent, LiveActivityIntent {
  static let title: LocalizedStringResource = "Quick Task"
  static let description = IntentDescription("Dictate a task for Skydive on your default Mac.")
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
  static let openAppWhenRun = false

  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    #if POCKETDIVE_EXTENSION
    return .result(dialog: "Open Pocketdive to finish setup.")
    #else
    let status = await QuickRecorder.shared.start(fromControl: true)
    return .result(dialog: IntentDialog(stringLiteral: status))
    #endif
  }
}

struct CancelQuickTask: LiveActivityIntent {
  static let title: LocalizedStringResource = "Cancel Quick Task"
  static let isDiscoverable = false
  @MainActor func perform() async throws -> some IntentResult {
    #if !POCKETDIVE_EXTENSION
    QuickRecorder.shared.cancel()
    #endif
    return .result()
  }
}

struct SendQuickTask: LiveActivityIntent {
  static let title: LocalizedStringResource = "Send Quick Task"
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
  static let isDiscoverable = false
  @MainActor func perform() async throws -> some IntentResult {
    #if !POCKETDIVE_EXTENSION
    QuickRecorder.shared.finishRecording()
    #endif
    return .result()
  }
}
