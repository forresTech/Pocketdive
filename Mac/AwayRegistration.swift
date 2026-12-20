// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import UniformTypeIdentifiers

struct AwayRegistration: Codable {
  let domain: String
  let key: String
  static let file = URL.applicationSupportDirectory.appending(path: "Pocketdive/away.json")

  static func read(_ url: URL) throws -> Self {
    let attrs = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard attrs.isRegularFile == true, let size = attrs.fileSize, size <= 4096 else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    guard value.domain.wholeMatch(of: #/[a-z0-9][a-z0-9.-]{1,240}[.][a-z]{2,24}/#) != nil,
          value.key.wholeMatch(of: #/[A-Za-z0-9_-]{43}/#) != nil else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return value
  }

  func install(at destination: URL) throws {
    let fm = FileManager.default
    let dir = destination.deletingLastPathComponent()
    try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let tmp = dir.appendingPathComponent(UUID().uuidString)
    guard fm.createFile(atPath: tmp.path, contents: try JSONEncoder().encode(self),
                        attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
    defer { try? fm.removeItem(at: tmp) }
    // Publish the complete file without ever replacing an existing registration.
    try fm.linkItem(at: tmp, to: destination)
  }
}

@MainActor extension Model {
  func importAway() {
    guard !testMode, child == nil, !installingMic, !Self.hasAwayConfig else { return }
    closePopover?()
    NSApp.activate()
    let picker = NSOpenPanel()
    picker.title = "Set up Away access"
    picker.message = "Choose the private away.json file prepared for this Mac."
    picker.allowedContentTypes = [.json]
    guard picker.runModal() == .OK, let url = picker.url else { return }
    do {
      let registration = try AwayRegistration.read(url)
      let prompt = NSAlert()
      prompt.messageText = "Use \(registration.domain) for Away access?"
      prompt.informativeText = "Only use a registration you trust. Sharing stays off until you turn it on and pair your iPhone."
      prompt.addButton(withTitle: "Save registration")
      prompt.addButton(withTitle: "Cancel")
      guard prompt.runModal() == .alertFirstButtonReturn, child == nil else { return }
      try registration.install(at: AwayRegistration.file)
      showAway()
      showSetup?()
    } catch {
      showMessage("Couldn’t set up Away access", "Check the file and make sure this Mac isn’t already registered.")
    }
  }
}
