// FocusGuard: when you start typing and the keys would go nowhere (no text box has focus, and VS Code, where
// Claude Code runs, isn't in front), it catches the keys, says so out loud, brings VS Code to the front and types
// them there, so nothing is lost. Typing into any real text box (Chrome, Gmail, Notes...) is never touched, nor are
// shortcuts (Cmd, Ctrl, Option).
// Needs Accessibility permission (System Settings > Privacy & Security > Accessibility > Focus Guard).
// SPDX-License-Identifier: MIT. Copyright (C) 2026 Patrick Kellogg (aikellogg.com)
import AppKit
import ApplicationServices

let targetBundle = "com.microsoft.VSCode"           // where Claude Code runs
// where in VS Code: "auto" (default: look each time), "terminal" or "extension".
// Force one with: defaults write com.aikellogg.focusguard place extension   (back to auto: defaults delete com.aikellogg.focusguard place)
let placeSetting = UserDefaults.standard.string(forKey: "place") ?? "auto"

// auto: Claude Code running in a VS Code terminal (a "claude" process with a terminal, started under VS Code) wins;
// else the Claude Code extension running; else the terminal
func currentPlace() -> String {
    if placeSetting == "terminal" || placeSetting == "extension" { return placeSetting }
    let ps = Process()
    ps.executableURL = URL(fileURLWithPath: "/bin/ps")
    ps.arguments = ["-axo", "pid=,ppid=,tty=,args="]
    let pipe = Pipe()
    ps.standardOutput = pipe
    guard (try? ps.run()) != nil else { return "terminal" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    ps.waitUntilExit()
    var parent: [Int: Int] = [:], name: [Int: String] = [:]
    var terminalClaude: [Int] = []
    var extensionRunning = false
    for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
        let f = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true).map(String.init)
        guard f.count >= 4, let pid = Int(f[0]), let ppid = Int(f[1]) else { continue }
        let args = f[3]                              // the command line (paths may have spaces)
        parent[pid] = ppid
        name[pid] = args
        if args.contains(".vscode/extensions/anthropic.claude-code") { extensionRunning = true }
        let prog = args.split(separator: " ").first.map(String.init) ?? ""
        if (prog == "claude" || prog.hasSuffix("/claude")) && f[2] != "??" { terminalClaude.append(pid) }
    }
    for pid in terminalClaude {                      // is it inside VS Code?
        var p = pid, hops = 0
        while let pp = parent[p], pp > 1, hops < 12 {
            if name[pp]?.contains("Visual Studio Code.app") == true { return "terminal" }
            p = pp; hops += 1
        }
    }
    return extensionRunning ? "extension" : "terminal"
}

// press ctrl+alt+shift+F19 (terminal) or F18 (extension): VS Code keybindings.json maps them to the focus commands
func focusClaudeInside() {
    let key: CGKeyCode = currentPlace() == "extension" ? 79 : 80      // F18, F19
    let src = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        if let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down) {
            e.flags = [.maskControl, .maskAlternate, .maskShift]
            e.setIntegerValueField(.eventSourceUserData, value: 0x46474644)
            e.post(tap: .cghidEventTap)
        }
    }
}
let message = "Out. Click."
let graceSeconds = 4.0                              // a click within this long: stay where you are
// After a click to stay: quiet everywhere until you go back to VS Code yourself (clicking into it, its terminal or
// Claude Code). Then it watches again.
var resting = false
// Off switch: Control+Option+F, or a click on "Focus: ON" in the menu bar. Says "Focus Guard off" / "on".
var paused = false
var statusItem: NSStatusItem?
var warnedApp: String? = nil
let synth = NSSpeechSynthesizer()
// When focus is outside: the song of the Musician Wren (uirapuru), number 1 in BIG SCREEN Birds of the World,
// instead of a voice. bird.m4a sits in the app's Resources (recording: Niels Krabbe, CC BY-SA 4.0, xeno-canto
// XC242525 via Wikimedia Commons). Without it, the voice says the old words.
let birdSound: NSSound? = {
    let candidates = [Bundle.main.url(forResource: "bird", withExtension: "m4a"),
                      URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
                        .appendingPathComponent("../Resources/bird.m4a").standardized]
    for case let u? in candidates where FileManager.default.fileExists(atPath: u.path) {
        if let s = NSSound(contentsOf: u, byReference: false) { return s }
    }
    return nil
}()
func sayOutside() {
    if let b = birdSound { b.stop(); b.currentTime = 0; b.play() } else { synth.startSpeaking(message) }
}
func stopOutside() { birdSound?.stop(); synth.stopSpeaking() }
var lastSpoken = Date.distantPast
var buffer: [String] = []                           // keys caught while moving focus
var moving = false
var tap: CFMachPort?

func frontBundle() -> String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }

// With several VS Code windows: the one you last typed into is where Claude Code is brought back (not just the one
// macOS used last). Its title, read when a key goes to VS Code.
var lastWindowTitle: String?

func vscodeApp() -> AXUIElement? {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: targetBundle).first else { return nil }
    return AXUIElementCreateApplication(app.processIdentifier)
}

func focusedWindowTitle() -> String? {
    guard let app = vscodeApp() else { return nil }
    var w: AnyObject?
    guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &w) == .success, let win = w else { return nil }
    var title: AnyObject?
    AXUIElementCopyAttributeValue(win as! AXUIElement, kAXTitleAttribute as CFString, &title)
    return title as? String
}

func raiseWindow(titled title: String) {
    guard let app = vscodeApp() else { return }
    var ws: AnyObject?
    guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ws) == .success,
          let wins = ws as? [AXUIElement] else { return }
    for w in wins {
        var t: AnyObject?
        AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &t)
        if (t as? String) == title {
            AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(w, kAXRaiseAction as CFString)
            return
        }
    }
}

// Is a text-entry element focused in the front app? (a field, a text area, an editable web field, a terminal)
var lastAnswerKnown = false                          // did the app say what's focused? (Chrome often says nothing)
func pasteNow() {                                    // Command V, marked as ours
    let src = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        if let e = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: down) {
            e.flags = .maskCommand
            e.setIntegerValueField(.eventSourceUserData, value: 0x46474644)
            e.post(tap: .cghidEventTap)
        }
    }
}
func textFocused(timeout: Float = 0.15) -> Bool {
    lastAnswerKnown = false
    let sys = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(sys, timeout)     // a slow or hung app never makes us wait long (macOS default: 6 s)
    var focused: AnyObject?
    // ask the front app itself first: Chrome often gives the Mac-wide question no answer
    // (the front app asked of macOS itself: NSWorkspace's answer can lag behind a click)
    var appRef: AnyObject?
    if AXUIElementCopyAttributeValue(sys, kAXFocusedApplicationAttribute as CFString, &appRef) == .success, let a = appRef {
        let ae = a as! AXUIElement
        AXUIElementSetMessagingTimeout(ae, timeout)
        if timeout > 1 { var pid: pid_t = 0; AXUIElementGetPid(ae, &pid); AXUIElementSetAttributeValue(ae, "AXManualAccessibility" as CFString, kCFBooleanTrue); dlog("front pid=\(pid)") }
        AXUIElementCopyAttributeValue(ae, kAXFocusedUIElementAttribute as CFString, &focused)
    } else if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
        let ae = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ae, timeout)
        if timeout > 1 { AXUIElementSetAttributeValue(ae, "AXManualAccessibility" as CFString, kCFBooleanTrue); dlog("front (workspace) pid=\(pid)") }
        AXUIElementCopyAttributeValue(ae, kAXFocusedUIElementAttribute as CFString, &focused)
    }
    if focused == nil { AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &focused) }
    guard let el = focused else { if timeout > 1 { dlog("no focused element") }; return false }
    let e = el as! AXUIElement
    lastAnswerKnown = true
    var role: AnyObject?
    AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &role)
    let r = role as? String ?? ""
    if timeout > 1 { dlog("focused role=\(r)") }
    if ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXSecureTextField"].contains(r) { return true }
    var settable: DarwinBoolean = false
    if AXUIElementIsAttributeSettable(e, kAXValueAttribute as CFString, &settable) == .success, settable.boolValue {
        return true                                  // (an editable web field, a custom text view)
    }
    var editable: AnyObject?                         // Chrome/Electron: contenteditable areas
    if AXUIElementCopyAttributeValue(e, "AXEditableAncestor" as CFString, &editable) == .success, editable != nil {
        return true
    }
    return false
}

func typeText(_ s: String) {
    let src = CGEventSource(stateID: .hidSystemState)
    for ch in s.utf16 {
        var c = ch
        if let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true),
           let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false) {
            for e in [down, up] {                    // plain letters: no modifier left over, marked as ours
                e.flags = []
                e.setIntegerValueField(.eventSourceUserData, value: 0x46474644)
            }
            down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
            up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }
}

// The keyboard handler never asks an app anything (a slow answer there froze all typing on the Mac, 2026-12-04):
// a background thread keeps this answer fresh, and a click or an app switch refreshes it at once.
var textFocusedCache = false
let debugLog = ProcessInfo.processInfo.environment["FG_DEBUG"] != nil || FileManager.default.fileExists(atPath: "/tmp/fg-debug")
func dlog(_ m: String) {
    guard debugLog else { return }
    let line = "\(Date()) \(m)\n"
    if let h = FileHandle(forWritingAtPath: "/tmp/fg-debug.log") { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); h.closeFile() }
    else { try? line.write(toFile: "/tmp/fg-debug.log", atomically: true, encoding: .utf8) }
}
let axQueue = DispatchQueue(label: "focusguard.ax", qos: .userInteractive)
var axBusy = false
func refreshTextFocused() {
    if axBusy { return }
    axBusy = true
    axQueue.async { let v = textFocused(); DispatchQueue.main.async { textFocusedCache = v; axBusy = false } }
}

var stayID = 0                                      // the current click-to-stay (a newer one replaces it)
var pendingID = 0                                   // the current warning (a click cancels it)
var warning = false                                 // true only while it waits for a click

func warnThenMove() {
    if Date().timeIntervalSince(lastSpoken) > 4 {
        lastSpoken = Date()
        sayOutside()
    }
    pendingID += 1
    warning = true
    warnedApp = frontBundle()
    let id = pendingID
    DispatchQueue.main.asyncAfter(deadline: .now() + graceSeconds) {
        if moving && warning && id == pendingID { warning = false; moveFocus() }   // no click: move
    }
}

// A click while warned: stay, quiet until you go back to VS Code. What you typed is kept: once the click has landed,
// it is typed into the text box you clicked; clicked somewhere with no text box, it goes on the clipboard (Command V).
func stayHere() {
    pendingID += 1
    warning = false
    moving = false
    let text = buffer.joined()
    buffer.removeAll()
    resting = true
    stopOutside()
    if text.isEmpty { synth.startSpeaking("Staying."); return }
    stayID += 1
    let myID = stayID
    // once the click has landed, a full answer (asked off the keyboard path, so typing never waits on it)
    axQueue.asyncAfter(deadline: .now() + 0.4) {
        // Chrome and Electron apps show what's in a web page only when asked: ask, then give them a moment
        // Watch up to 6 s: the first click into another app may only bring it forward; a second click puts you in the box
        var inBox = false
        let until = Date().addingTimeInterval(6)
        while !inBox && Date() < until && stayID == myID { inBox = textFocused(timeout: 1.0); if !inBox { usleep(200_000) } }
        dlog("stay: text=\(text.debugDescription) inBox=\(inBox)")
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.15)
        DispatchQueue.main.async {
            textFocusedCache = inBox
            if stayID != myID { return }
            if inBox {
                typeText(text)
                synth.startSpeaking("Staying.")
            } else {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                synth.startSpeaking("Staying. Command V pastes it.")
            }
        }
    }
}

func moveFocus() {
    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: targetBundle).first {
        app.activate()
        if let t = lastWindowTitle { raiseWindow(titled: t) }   // the window you were typing in
    } else {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: targetBundle) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        if frontBundle() == targetBundle { focusClaudeInside() }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
        moving = false
        let text = buffer.joined()
        buffer.removeAll()
        if frontBundle() == targetBundle, !text.isEmpty { typeText(text) }
    }
}

let callback: CGEventTapCallBack = { _, type, event, _ in
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
        dlog("click moving=\(moving) warning=\(warning) buffer=\(buffer)")
        if moving && warning { DispatchQueue.main.async { stayHere() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { refreshTextFocused() }
        return Unmanaged.passUnretained(event)        // the click itself goes through, always
    }
    guard type == .keyDown else { return Unmanaged.passUnretained(event) }
    if event.getIntegerValueField(.eventSourceUserData) == 0x46474644 { return Unmanaged.passUnretained(event) }
    let flags = event.flags
    // Control+Option+F (key 3), no Command/Shift: on/off
    if event.getIntegerValueField(.keyboardEventKeycode) == 3, flags.contains(.maskControl), flags.contains(.maskAlternate),
       !flags.contains(.maskCommand), !flags.contains(.maskShift) {
        if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { DispatchQueue.main.async { togglePaused() } }
        return nil
    }
    dlog("key paused=\(paused) moving=\(moving) front=\(frontBundle() ?? "-") textCache=\(textFocusedCache) resting=\(resting) flags=\(flags.rawValue)")
    if paused { return Unmanaged.passUnretained(event) }
    if flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate) {
        return Unmanaged.passUnretained(event)        // shortcuts: never
    }
    if moving {                                      // still moving: keep collecting
        if let s = NSEvent(cgEvent: event)?.characters { buffer.append(s) }
        return nil
    }
    if frontBundle() == targetBundle {
        DispatchQueue.main.async { if let t = focusedWindowTitle() { lastWindowTitle = t } }
        return Unmanaged.passUnretained(event)
    }
    if textFocusedCache { return Unmanaged.passUnretained(event) }
    if resting { return Unmanaged.passUnretained(event) }   // you chose to stay: quiet until you go back to VS Code
    // typing into nothing: catch it, say so, move to Claude Code
    if let s = NSEvent(cgEvent: event)?.characters, !s.isEmpty,
       let u = s.unicodeScalars.first, !CharacterSet.controlCharacters.contains(u) || s == "\r" {
        buffer.append(s == "\r" ? "" : s)
    }
    moving = true
    dlog("caught key, buffer=\(buffer) front=\(frontBundle() ?? "-")")
    DispatchQueue.main.async { warnThenMove() }
    return nil
}

func showState() {
    statusItem?.button?.title = paused ? "Focus: OFF  ⌃⌥F" : "Focus: ON  ⌃⌥F"
    statusItem?.button?.toolTip = "Control + Option + F (⌃⌥F), or click here, turns Focus Guard " + (paused ? "on" : "off")
}
func togglePaused() {
    paused.toggle()
    pendingID += 1; warning = false; moving = false; buffer.removeAll(); resting = false
    synth.stopSpeaking()
    synth.startSpeaking(paused ? "Focus Guard off." : "Focus Guard on.")
    writeStatus(paused ? "off" : "on")
    showState()
}
final class MenuTarget: NSObject { @objc func clicked() { togglePaused() } }
let menuTarget = MenuTarget()

// status for the VS Code extension: ~/Library/Application Support/Focus Guard/status ("waiting-for-permission" / "on")
let statusDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Focus Guard")
func writeStatus(_ s: String) {
    try? FileManager.default.createDirectory(at: statusDir, withIntermediateDirectories: true)
    try? s.write(to: statusDir.appendingPathComponent("status"), atomically: true, encoding: .utf8)
}

// no permission yet: ask once (out loud too), then wait for the switch instead of quitting
let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
if !AXIsProcessTrustedWithOptions(opts) {
    writeStatus("waiting-for-permission")
    print("Focus Guard needs Accessibility permission: System Settings > Privacy & Security > Accessibility")
    synth.startSpeaking("Focus Guard needs one switch turned on, in Privacy and Security, Accessibility.")
    while !AXIsProcessTrusted() {
        RunLoop.current.run(until: Date().addingTimeInterval(2))
    }
    synth.startSpeaking("Focus Guard is on.")
}
// You went back to VS Code yourself: watching again
NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil,
                                                  queue: .main) { n in
    let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    if app?.bundleIdentifier == targetBundle { resting = false }
}
NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil,
                                                  queue: .main) { _ in refreshTextFocused() }
Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in refreshTextFocused() }
refreshTextFocused()
let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
    | CGEventMask(1 << CGEventType.rightMouseDown.rawValue) | CGEventMask(1 << CGEventType.otherMouseDown.rawValue)
tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                        eventsOfInterest: mask, callback: callback, userInfo: nil)
guard let t = tap else {
    writeStatus("waiting-for-permission")
    print("Focus Guard: couldn't watch the keyboard (permission). Turn the switch off and on, then start it again.")
    exit(1)
}
writeStatus("on")
let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
CGEvent.tapEnable(tap: t, enable: true)
print("Focus Guard is on: typing into nothing moves you to Claude Code.")
NSApplication.shared.setActivationPolicy(.accessory)
statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
statusItem?.button?.target = menuTarget
statusItem?.button?.action = #selector(MenuTarget.clicked)
showState()
NSApplication.shared.run()
