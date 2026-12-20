// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Carbon
import Security

@MainActor final class Listening {
  enum Action { case start, stop, pending }
  var work: Task<Void, Never>?
  private(set) var managed = false
  private(set) var stopping = false
  private var listening = false
  var ready: (() -> Void)?
  var hotkey: EventHotKeyRef?
  var report: ((String) -> Void)?
  func register() -> Bool {
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let ok = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, _, ctx in
        guard let ctx else { return OSStatus(eventNotHandledErr) }
        let listener = Unmanaged<Listening>.fromOpaque(ctx).takeUnretainedValue()
        Task { @MainActor in listener.toggle() }
        return noErr
      }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    guard ok == noErr else { return false }
    return RegisterEventHotKey(
      UInt32(kVK_Space), UInt32(controlKey | optionKey),
      EventHotKeyID(signature: 0x5044_4956, id: 1), GetApplicationEventTarget(), 0, &hotkey)
      == noErr
  }
  func attr(_ el: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, key as CFString, &value) == .success else { return nil }
    return value
  }
  private func skydiveRoot() -> AXUIElement? {
    guard AXIsProcessTrusted(),
      let app = NSRunningApplication.runningApplications(
        withBundleIdentifier: "com.openai.sky.dive"
      ).first
    else { return nil }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.25)
    return root
  }

  // Only consult Skydive's Session menu. Never use the front app's menu
  // or the broader Stop Skydive command, which can cancel an active task.
  func voiceMenu() -> (Action, AXUIElement)? {
    guard let root = skydiveRoot(), let bar = attr(root, kAXMenuBarAttribute) else { return nil }
    func children(_ item: AXUIElement) -> [AXUIElement] {
      attr(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    guard let session = children(bar as! AXUIElement).first(where: {
      attr($0, kAXTitleAttribute) as? String == "Session"
    }) else { return nil }
    for item in children(session).flatMap(children) {
      guard attr(item, kAXEnabledAttribute) as? Bool == true else { continue }
      switch attr(item, kAXTitleAttribute) as? String {
      case "Start Voice": return (.start, item)
      case "Stop Voice": return (.stop, item)
      default: continue
      }
    }
    return nil
  }

  // A positive enabled-to-disabled transition on a task action is the
  // only completion signal we use. Never press the task's Stop command.
  func taskRunning() -> Bool? {
    guard let root = skydiveRoot(), let bar = attr(root, kAXMenuBarAttribute) else { return nil }
    func children(_ item: AXUIElement) -> [AXUIElement] {
      attr(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    let menus = children(bar as! AXUIElement).filter { attr($0, kAXTitleAttribute) as? String == "Session" }
    for item in menus.flatMap(children).flatMap(children) {
      if let name = attr(item, kAXTitleAttribute) as? String, ["Stop Task", "Stop Skydive"].contains(name) {
        return attr(item, kAXEnabledAttribute) as? Bool
      }
    }
    return nil
  }

  func button() -> (Action, AXUIElement)? {
    guard let root = skydiveRoot() else { return nil }
    let windows = attr(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
    var nodes = windows.filter { attr($0, kAXTitleAttribute) as? String == "Skydive Launcher" }
    if nodes.isEmpty { nodes = windows }
    var idle: AXUIElement?
    var remaining = 100
    while let el = nodes.popLast(), remaining > 0 {
      remaining -= 1
      if attr(el, kAXRoleAttribute) as? String == kAXButtonRole {
        for key in [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute] {
          switch attr(el, key) as? String {
          case "Speak to Skydive", "Unmute microphone": idle = el
          case "Mute microphone": return (.stop, el)
          case "Cancel voice connection": return (.pending, el)
          default: break
          }
        }
      }
      if let children = attr(el, kAXChildrenAttribute) as? [AXUIElement] {
        nodes.append(contentsOf: children)
      }
    }
    return idle.map { (.start, $0) }
  }
  func press(_ b: AXUIElement) -> Bool {
    AXUIElementPerformAction(b, kAXPressAction as CFString) == .success
  }
  func toggle() {
    guard !stopping else { return }
    if let (state, b) = button(), state != .start {
      work?.cancel()
      if !press(b) { report?("Couldn’t mute Skydive. Check its microphone.") }
      return
    }
    start(remote: false)
  }
  // ChatGPT installs a per-user copy for launching. Only prefer it when it
  // satisfies the bundled app's signing requirement, including the publisher.
  static var skydiveURL: URL? {
    guard let parent = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex")
      ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.chat") else { return nil }
    let bundled = parent.appendingPathComponent("Contents/Resources/Skydive.app")
    guard Bundle(url: bundled)?.bundleIdentifier == "com.openai.sky.dive" else { return nil }
    let installed = URL.homeDirectory.appending(path: ".codex/skydive/Skydive.app")
    return matchesPublisher(installed, reference: bundled) ? installed : bundled
  }

  static func matchesPublisher(_ candidate: URL, reference: URL) -> Bool {
    var original: SecStaticCode?
    var app: SecStaticCode?
    var requirement: SecRequirement?
    let flags = SecCSFlags()
    guard SecStaticCodeCreateWithPath(reference as CFURL, flags, &original) == errSecSuccess,
      let original, SecCodeCopyDesignatedRequirement(original, flags, &requirement) == errSecSuccess,
      let requirement, SecStaticCodeCreateWithPath(candidate as CFURL, flags, &app) == errSecSuccess,
      let app else { return false }
    return SecStaticCodeCheckValidity(app, flags, requirement) == errSecSuccess
  }

  private func openSkydive() async -> Bool {
    guard let url = Self.skydiveURL else { return false }
    let options = NSWorkspace.OpenConfiguration()
    options.activates = true
    options.createsNewApplicationInstance = false
    // Launch Services may return success for a process that immediately exits.
    // Retry that case once, without pressing the mic a second time.
    for attempt in 0...1 {
      guard !Task.isCancelled else { return false }
      if let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: options) {
        for _ in 0..<40 {
          guard !Task.isCancelled else { return false }
          if app.isTerminated { break }
          if button() != nil { return true }
          try? await Task.sleep(for: .milliseconds(125))
        }
        if !app.isTerminated { return true }
      }
      if attempt == 0 { try? await Task.sleep(for: .milliseconds(500)) }
    }
    return false
  }

  func start(remote: Bool, launchIfNeeded: Bool = false) {
    work?.cancel()
    stopping = false
    listening = false
    if remote { managed = true }
    work = Task { [weak self] in
      guard let self else { return }
      guard AXIsProcessTrusted() else {
        report?("Allow Pocketdive in Accessibility to operate Skydive’s microphone button.")
        return
      }
      if remote {
        for _ in 0..<12 {
          if let cable = Inputs.cable, Inputs.current == cable { break }
          try? await Task.sleep(for: .milliseconds(50))
        }
        guard !Task.isCancelled else { return }
        guard let cable = Inputs.cable, Inputs.current == cable else {
          report?("Skydive stayed muted. In Settings → Advanced, turn on “Use iPhone as Mac mic” and try again.")
          return
        }
      }
      if remote && launchIfNeeded,
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.sky.dive").isEmpty {
        let opened = await openSkydive()
        guard !Task.isCancelled else { return }
        guard opened else {
          report?("Skydive didn’t stay open. Open it in ChatGPT and try again.")
          return
        }
      }
      guard !Task.isCancelled else { return }
      guard
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.sky.dive")
          .isEmpty
      else {
        report?("Open Skydive in ChatGPT first.")
        return
      }
      if button() == nil {
        // Open the launcher once. Never send a blind Command-D to the front app.
        for down in [true, false] {
          let e = CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: down)
          e?.flags = .maskControl
          e?.post(tap: .cghidEventTap)
        }
      }
      var requested = false
      for _ in 0..<64 {
        guard !Task.isCancelled else { return }
        if remote && (Inputs.cable == nil || Inputs.current != Inputs.cable) {
          report?("Phone microphone disconnected. Check your Mac input.")
          return
        }
        if let (state, b) = button() {
          if state == .stop {
            listening = true
            if remote { ready?() }
            report?("")
            return
          }
          if state == .pending { requested = true }
          if state == .start && !requested {
            requested = press(b)
            if !requested { break }
          }
        }
        try? await Task.sleep(for: .milliseconds(125))
      }
      if !Task.isCancelled { report?("Check Skydive. Listening couldn’t be confirmed.") }
    }
  }
  // Stop and verify by reading Skydive's own controls. A successful AXPress
  // alone never confirms that the microphone has stopped.
  func finish(force: Bool = false, completion: @escaping (Bool) -> Void) {
    guard managed || force else { completion(true); return }
    guard !stopping else { return }
    work?.cancel()
    stopping = true
    var check = StopListening(starting: !listening)
    func sample() -> Bool {
      guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.sky.dive").isEmpty
      else { return true }
      let current = button()
      let menu = check.needsMenu(current?.0) ? voiceMenu() : nil
      switch check.check(current?.0, menu: menu?.0) {
      case .confirmed: return true
      case .stopVoice:
        if case let (.stop, item)? = menu, attr(item, kAXTitleAttribute) as? String == "Stop Voice",
          press(item) { check.stoppedViaMenu() }
      case .press:
        // Re-read before pressing. The same element may already say Unmute.
        if let (state, element) = current, state != .start,
          let (latest, target) = button(), latest == state, CFEqual(element, target),
          press(target) { check.pressed(state) }
      case .wait: break
      }
      return false
    }
    let alreadyOff = sample()
    work = Task { [weak self] in
      guard let self else { return }
      var confirmed = alreadyOff
      for _ in 0..<64 {
        if confirmed { break }
        do { try await Task.sleep(for: .milliseconds(125)) } catch { return }
        guard !Task.isCancelled else { return }
        confirmed = sample()
      }
      guard !Task.isCancelled else { return }
      stopping = false
      managed = !confirmed
      listening = false
      report?(confirmed ? "" : "Phone muted. Check Skydive’s microphone on this Mac.")
      completion(confirmed)
    }
  }
}
