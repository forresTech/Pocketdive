// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Security

let files = FileManager.default
let installed = URL(fileURLWithPath: "/Applications/Pocketdive.app")
let payload = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Pocketdive.app")
let appID = "local.pocketdive.mac"

func verified(_ url: URL, against reference: URL) -> Bool {
  var code: SecStaticCode?
  var original: SecStaticCode?
  var requirement: SecRequirement?
  let flags = SecCSFlags()
  return (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
    && Bundle(url: url)?.bundleIdentifier == appID
    && SecStaticCodeCreateWithPath(reference as CFURL, flags, &original) == errSecSuccess
    && SecCodeCopyDesignatedRequirement(original!, flags, &requirement) == errSecSuccess
    && SecStaticCodeCreateWithPath(url as CFURL, flags, &code) == errSecSuccess
    && SecStaticCodeCheckValidity(code!, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode), requirement) == errSecSuccess
}

func version(_ url: URL) -> Int {
  Int(Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
}

func alert(_ title: String, _ message: String, confirm: Bool = false) -> Bool {
  let box = NSAlert()
  box.messageText = title
  box.informativeText = message
  box.addButton(withTitle: confirm ? "Update Pocketdive" : "OK")
  if confirm { box.addButton(withTitle: "Cancel") }
  NSApp.activate()
  return box.runModal() == .alertFirstButtonReturn
}

func swap(_ staged: URL, _ current: URL) throws {
  guard verified(staged, against: payload), verified(current, against: payload),
        renamex_np(staged.path, current.path, UInt32(RENAME_SWAP)) == 0 else {
    throw CocoaError(.fileWriteNoPermission)
  }
}

func update() throws {
  guard verified(payload, against: payload), verified(installed, against: payload) else {
    _ = alert("Couldn’t verify Pocketdive", "Keep your signed copy in Applications. This update can’t replace a different app.")
    return
  }
  guard version(payload) > version(installed) else {
    _ = alert("Already up to date", "Your installed build is the same or newer.")
    return
  }
  guard alert("Update Pocketdive?", "Build \(version(payload)) will replace the copy in Applications. This ends any active session. Your settings and pairing stay on this Mac. Turn Away access back on after the update.", confirm: true) else { return }
  let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: installed, create: true)
  defer { try? files.removeItem(at: folder) }
  let staged = folder.appendingPathComponent("Pocketdive.app")
  try files.copyItem(at: payload, to: staged)
  guard verified(staged, against: payload) else { throw CocoaError(.fileReadCorruptFile) }
  let running = NSRunningApplication.runningApplications(withBundleIdentifier: appID)
    .filter { $0.bundleURL?.standardizedFileURL.path == installed.path }
  for app in running { app.terminate() }
  let until = Date().addingTimeInterval(8)
  while running.contains(where: { !$0.isTerminated }) {
    guard Date() < until else { throw CocoaError(.fileWriteUnknown) }
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
  }
  try swap(staged, installed)
  guard NSWorkspace.shared.open(installed) else {
    try swap(staged, installed)
    _ = NSWorkspace.shared.open(installed)
    throw CocoaError(.executableLoad)
  }
}

if CommandLine.arguments.contains("--self-test") {
  let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try files.createDirectory(at: temp, withIntermediateDirectories: true)
  defer { try? files.removeItem(at: temp) }
  let a = temp.appendingPathComponent("a.app"), b = temp.appendingPathComponent("b.app")
  try files.copyItem(at: installed, to: a)
  try files.copyItem(at: payload, to: b)
  guard version(a) < version(b) else { exit(1) }
  try swap(b,a)
  guard verified(a, against: payload) else { exit(1) }
  print("PASS: signed bundle swap on private temporary copies")
} else {
  _ = NSApplication.shared
  NSApp.setActivationPolicy(.accessory)
  do { try update() }
  catch { _ = alert("Couldn’t finish the update", "Quit Pocketdive and try again using an account that can write to Applications.") }
}
