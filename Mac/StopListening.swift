// SPDX-License-Identifier: GPL-3.0-only
import Foundation

// A pending connection can become live while cancellation is in flight.
// Avoid repeating a successful toggle, even if the UI is slow to update.
struct StopListening {
  enum Step { case wait, press, stopVoice, confirmed }
  private var acknowledged: Listening.Action?
  private var idleSamples = 0
  private var nextPress = 0
  private var ticks = 0
  private var usedMenu = false
  private let minimumTicks: Int

  init(starting: Bool) {
    minimumTicks = starting ? 12 : 4
  }

  // Give the normal mic button a second to settle before consulting Session.
  func needsMenu(_ button: Listening.Action?) -> Bool {
    ticks >= 8 && button != .start
  }

  mutating func check(_ state: Listening.Action?, menu: Listening.Action? = nil) -> Step {
    ticks += 1
    if state == .start || (state == nil && menu == .start) {
      idleSamples += 1
      // A hidden launcher needs a longer run of positive 'Start Voice' readings.
      return idleSamples >= (state == nil ? 8 : 4) && ticks >= minimumTicks ? .confirmed : .wait
    }
    idleSamples = 0
    guard ticks >= nextPress else { return .wait }
    if menu == .stop && !usedMenu {
      nextPress = ticks + 8
      return .stopVoice
    }
    guard let state, state != acknowledged, !usedMenu else { return .wait }
    nextPress = ticks + 4
    return .press
  }

  mutating func pressed(_ state: Listening.Action) { acknowledged = state }
  mutating func stoppedViaMenu() { usedMenu = true }
}
