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
    .description("Speak a task for Skydive on a paired Mac.")
  }
}

private struct TaskPanel: View {
  let context: ActivityViewContext<QuickActivity>
  private var state: QuickActivity.ContentState { context.state }
  private var macs: [String] { context.attributes.macs }
  private var picking: Bool {
    !context.isStale && (state.choosing || (state.recording && macs.count > 1))
  }

  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 10) {
        Image(systemName: state.choosing ? "desktopcomputer" : state.recording ? "waveform" : "paperplane.fill")
          .foregroundStyle(.cyan).font(.title2)
        VStack(alignment: .leading, spacing: 1) {
          if !picking, let index = state.selected, macs.indices.contains(index) {
            Text(macs[index]).privacySensitive().lineLimit(1).truncationMode(.middle)
              .font(.caption).foregroundStyle(.secondary)
          }
          Text(state.message).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
        }
        Spacer(minLength: 0)
        if !context.isStale && (state.recording || state.choosing) {
          Button(intent: CancelQuickTask(activityID: context.activityID)) {
            Image(systemName: "xmark").frame(width: 32, height: 36)
          }.accessibilityLabel("Cancel").buttonStyle(.bordered)
          if state.recording {
            Button(intent: SendQuickTask(activityID: context.activityID)) {
              Image(systemName: state.selected == nil ? "stop.fill" : "arrow.up").frame(width: 32, height: 36)
            }.accessibilityLabel(state.selected == nil ? "Finish recording" : "Send now")
              .buttonStyle(.borderedProminent).tint(.blue)
          }
        }
      }.buttonBorderShape(.circle)
      if picking {
        HStack(spacing: 6) {
          ForEach(macs.indices, id: \.self) { index in
            let selected = state.selected == index
            Button(intent: ChooseQuickMac(activityID: context.activityID, index: index)) {
              HStack(spacing: 5) {
                if selected { Image(systemName: "checkmark") }
                Text(macs[index]).privacySensitive().lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.8)
              }.font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 30)
            }.buttonStyle(.borderedProminent)
              .tint(selected ? Color.blue : Color.white.opacity(0.14))
              .accessibilityAddTraits(selected ? .isSelected : [])
          }
        }.buttonBorderShape(.capsule)
      }
    }.foregroundStyle(.white)
  }
}

struct RecordingStatus: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: QuickActivity.self) { context in
      TaskPanel(context: context).padding(14)
        .activityBackgroundTint(Color(red: 0.05, green: 0.098, blue: 0.17))
        .activitySystemActionForegroundColor(.white)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.bottom) { TaskPanel(context: context) }
      } compactLeading: {
        Image(systemName: "waveform").foregroundStyle(.cyan)
      } compactTrailing: {
        Image(systemName: context.state.choosing ? "desktopcomputer" : context.state.recording ? "mic.fill" : "paperplane.fill")
      } minimal: {
        Image(systemName: context.state.choosing ? "desktopcomputer" : "waveform").foregroundStyle(.cyan)
      }
    }
  }
}
