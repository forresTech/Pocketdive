// SPDX-License-Identifier: GPL-3.0-only
import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main struct PocketdiveControls: WidgetBundle {
  var body: some Widget {
    QuickControl()
    RecordingStatus()
  }
}

struct QuickControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "Pocketdive.QuickTask") {
      ControlWidgetButton(action: QuickTaskIntent()) {
        Label("Quick Task", systemImage: "waveform.badge.mic")
      }.tint(.blue)
    }
    .displayName("Quick Task")
    .description("Speak a task for Skydive on your default Mac.")
  }
}

private struct Actions: View {
  var body: some View {
    HStack(spacing: 12) {
      Button(intent: CancelQuickTask()) {
        Image(systemName: "xmark").frame(width: 32, height: 36)
      }.accessibilityLabel("Cancel").buttonStyle(.bordered)
      Button(intent: SendQuickTask()) {
        Image(systemName: "arrow.up").frame(width: 32, height: 36)
      }.accessibilityLabel("Send now").buttonStyle(.borderedProminent).tint(.blue)
    }.buttonBorderShape(.circle)
  }
}

struct RecordingStatus: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: QuickActivity.self) { context in
      HStack(spacing: 12) {
        Image(systemName: context.state.recording ? "waveform" : "paperplane.fill")
          .foregroundStyle(.cyan).font(.title2)
        VStack(alignment: .leading, spacing: 3) {
          Text("Pocketdive").font(.caption.weight(.medium)).foregroundStyle(.secondary)
          Text(context.state.message).font(.headline)
        }
        Spacer(minLength: 0)
        if context.state.recording { Actions() }
      }.padding().foregroundStyle(.white)
        .activityBackgroundTint(Color(red: 0.05, green: 0.098, blue: 0.17))
        .activitySystemActionForegroundColor(.white)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.center) { Text(context.state.message).font(.headline) }
        DynamicIslandExpandedRegion(.bottom) { if context.state.recording { Actions() } }
      } compactLeading: {
        Image(systemName: "waveform").foregroundStyle(.cyan)
      } compactTrailing: {
        Image(systemName: context.state.recording ? "mic.fill" : "paperplane.fill")
      } minimal: { Image(systemName: "waveform").foregroundStyle(.cyan) }
    }
  }
}
