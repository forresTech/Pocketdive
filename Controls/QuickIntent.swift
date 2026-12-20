// SPDX-License-Identifier: GPL-3.0-only
import ActivityKit
import AppIntents

struct QuickActivity: ActivityAttributes {
  // Display names only. The app keeps the matching peers in memory for this activity.
  let macs: [String]

  struct ContentState: Codable, Hashable {
    let message: String
    let recording: Bool
    var selected: Int? = nil
    var choosing = false
  }
}

// Both system intents run in Pocketdive's process. The extension has no Keychain access.
struct QuickTaskIntent: AudioRecordingIntent, LiveActivityIntent {
  static let title: LocalizedStringResource = "Quick Task"
  static let description = IntentDescription("Dictate a task for Skydive on a paired Mac.")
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

struct ChooseQuickMac: LiveActivityIntent {
  static let title: LocalizedStringResource = "Choose Mac"
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
  static let isDiscoverable = false
  @Parameter(title: "Activity") var activityID: String
  @Parameter(title: "Mac") var index: Int

  init() {}
  init(activityID: String, index: Int) {
    self.activityID = activityID
    self.index = index
  }

  @MainActor func perform() async throws -> some IntentResult {
    #if !POCKETDIVE_EXTENSION
    await QuickRecorder.shared.choose(index, for: activityID)
    #endif
    return .result()
  }
}

struct CancelQuickTask: LiveActivityIntent {
  static let title: LocalizedStringResource = "Cancel Quick Task"
  static let isDiscoverable = false
  @Parameter(title: "Activity") var activityID: String

  init() {}
  init(activityID: String) { self.activityID = activityID }

  @MainActor func perform() async throws -> some IntentResult {
    #if !POCKETDIVE_EXTENSION
    if QuickRecorder.shared.activityID == activityID { QuickRecorder.shared.cancel() }
    #endif
    return .result()
  }
}

struct SendQuickTask: LiveActivityIntent {
  static let title: LocalizedStringResource = "Send Quick Task"
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
  static let isDiscoverable = false
  @Parameter(title: "Activity") var activityID: String

  init() {}
  init(activityID: String) { self.activityID = activityID }

  @MainActor func perform() async throws -> some IntentResult {
    #if !POCKETDIVE_EXTENSION
    if QuickRecorder.shared.activityID == activityID { QuickRecorder.shared.finishRecording() }
    #endif
    return .result()
  }
}
