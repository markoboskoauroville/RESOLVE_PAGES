// Resolve Pages (Mantra): Command-Tab for DaVinci Resolve's pages. While Resolve is in front, ⌥` (the shortcut is his)
// opens a row of the pages in the middle of the screen, most recent first; each ` steps, ⇧ steps back, letting go of
// ⌥ opens the lit one, a quick tap jumps back to the last page. The current page's three letters sit in the menu
// bar, a click there lists the ring. Replaces MANTRA_STAR apps/pages.lua + overlay/pagebadge.lua (Marko, 13.10.2026:
// "no more Lua, only Swift"). The hand inside Resolve is helper/pages_helper.py (Resolve's scripting API, one line
// per command over stdin/stdout: "open edit", "pages", "quit" in; "page edit", "pages a,b", "waiting", "error …" out).
// Without it, Shift+2..8 is sent to Resolve. The same state file as before, ~/.config/pages.json.
// v2 (31.10.2026, Marko: "Each needs to have the same user interface elements. On, off and top. Please build it in every
// application"): the first row ON OFF … name … TOP ✕ in the hidden title bar (TopRow, MANTRA_MANIFEST swift-apps.md).
// OFF quits the app (the helper is stopped, the menu-bar word and the shortcut go); TOP keeps the window above every other.
import SwiftUI
import AppKit
import Carbon.HIToolbox

let VERSION = 4
let RELEASES = "https://github.com/markoboskoauroville/RESOLVE_PAGES/releases/latest"
let BUNDLE = "com.blackmagic-design.DaVinciResolve"
let PYTHON = NSHomeDirectory() + "/.pyenv/versions/3.10.14/bin/python3"
let HELPER = Bundle.main.path(forResource: "pages_helper", ofType: "py") ?? NSHomeDirectory() + "/Developer/RESOLVE_PAGES/helper/pages_helper.py"
let STATE = URL(fileURLWithPath: NSHomeDirectory() + "/.config/pages.json")
let PREFS = NSHomeDirectory() + "/Library/Preferences/Blackmagic Design/DaVinci Resolve"

let ORDER = ["media", "cut", "edit", "fusion", "color", "fairlight", "deliver", "photo"]
let NAME = ["media": "Media", "cut": "Cut", "edit": "Edit", "fusion": "Fusion", "color": "Color", "fairlight": "Fairlight",
            "deliver": "Deliver", "photo": "Photo", "none": "no page"]
let CODE = ["media": "MED", "cut": "CUT", "edit": "EDT", "fusion": "FUS", "color": "COL", "fairlight": "FAI",
            "deliver": "DEL", "photo": "PHO", "none": "---"]
let SHIFTKEY: [String: Int] = ["media": kVK_ANSI_2, "cut": kVK_ANSI_3, "edit": kVK_ANSI_4, "fusion": kVK_ANSI_5,
                               "color": kVK_ANSI_6, "fairlight": kVK_ANSI_7, "deliver": kVK_ANSI_8]
let DEFAULT_HOTKEY = "alt+`"

let GREEN = Color(red: 0x33/255, green: 0xD1/255, blue: 0x7A/255)
let GREY = Color(red: 0x7A/255, green: 0x80/255, blue: 0x87/255)
let AMBER = Color(red: 0xE8/255, green: 0xA3/255, blue: 0x3D/255)
let INK = Color(red: 0x0B/255, green: 0x0D/255, blue: 0x10/255)

func readState() -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(contentsOf: STATE))) as? [String: Any] ?? [:] }
func writeState(_ change: (inout [String: Any]) -> Void) {
    var s = readState(); change(&s)
    try? FileManager.default.createDirectory(at: STATE.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? JSONSerialization.data(withJSONObject: s).write(to: STATE)
}
func resolveApp() -> NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: BUNDLE).first }

let KEYS: [String: Int] = ["`": kVK_ANSI_Grave, "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
    "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
    "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S,
    "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
    "tab": kVK_Tab, "space": kVK_Space, "f13": kVK_F13, "f14": kVK_F14, "f15": kVK_F15, "f16": kVK_F16, "f17": kVK_F17,
    "f18": kVK_F18, "f19": kVK_F19]
func parseHotkey(_ t: String) -> (UInt32, UInt32)? {
    var mods: UInt32 = 0; var key: UInt32?
    for p in t.split(whereSeparator: { $0 == "+" || $0 == " " }).map({ $0.lowercased() }) {
        switch p {
        case "ctrl", "control": mods |= UInt32(controlKey)
        case "alt", "option", "opt": mods |= UInt32(optionKey)
        case "cmd", "command": mods |= UInt32(cmdKey)
        case "shift": mods |= UInt32(shiftKey)
        default: if let k = KEYS[p] { key = UInt32(k) }
        }
    }
    return key.map { (mods, $0) }
}
func carbonToCocoa(_ m: UInt32) -> NSEvent.ModifierFlags {
    var f: NSEvent.ModifierFlags = []
    if m & UInt32(controlKey) != 0 { f.insert(.control) }; if m & UInt32(optionKey) != 0 { f.insert(.option) }
    if m & UInt32(cmdKey) != 0 { f.insert(.command) }; if m & UInt32(shiftKey) != 0 { f.insert(.shift) }
    return f
}

// MARK: the menu-bar word

enum BarWords {
    static let rest = NSColor(srgbRed: 0xe9 / 255.0, green: 0x85 / 255.0, blue: 0x3b / 255.0, alpha: 1)   // the kit orange (Marko, 26.12.2026)

    static func title(_ words: String) -> NSAttributedString {
        NSAttributedString(string: words, attributes: [.font: NSFont.menuBarFont(ofSize: 0), .foregroundColor: rest])
    }

    /// For tests/bar_colour_test.py: draws the word into a bitmap and returns the colour of the most solid pixel.
    static func drawnColour() -> String {
        let t = title("EDT")
        let w = Int(t.size().width.rounded(.up)) * 4, h = Int(t.size().height.rounded(.up)) * 4
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return "no bitmap" }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x: 4, y: 4)
        t.draw(at: .zero)
        NSGraphicsContext.restoreGraphicsState()
        var best: NSColor?
        for x in 0..<w { for y in 0..<h {
            if let c = rep.colorAt(x: x, y: y), c.alphaComponent > (best?.alphaComponent ?? 0.5) { best = c }
        } }
        guard let c = best else { return "nothing drawn" }
        return String(format: "#%02x%02x%02x", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}

// MARK: the row of pages, like ⌘Tab's

final class HUD {
    let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    init() {
        panel.level = .popUpMenu; panel.isOpaque = false; panel.backgroundColor = .clear; panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }
    func show(_ list: [String], _ sel: Int) {
        let cellW: CGFloat = 150, cellH: CGFloat = 66, pad: CGFloat = 14
        let w = CGFloat(list.count) * cellW + pad * 2, h = cellH + pad * 2
        let v = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h)); v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.88).cgColor; v.layer?.cornerRadius = 18
        for (i, page) in list.enumerated() {
            let x = pad + CGFloat(i) * cellW, lit = i == sel
            if lit {
                let hl = NSView(frame: NSRect(x: x + 4, y: pad, width: cellW - 8, height: cellH)); hl.wantsLayer = true
                hl.layer?.backgroundColor = NSColor(white: 1, alpha: 0.22).cgColor; hl.layer?.cornerRadius = 12; v.addSubview(hl)
            }
            let n = NSTextField(labelWithString: NAME[page] ?? page); n.font = .systemFont(ofSize: 21); n.alignment = .center
            n.textColor = NSColor(white: 1, alpha: lit ? 1 : 0.6); n.frame = NSRect(x: x, y: pad + 26, width: cellW, height: 28); v.addSubview(n)
            let c = NSTextField(labelWithString: CODE[page] ?? ""); c.font = .systemFont(ofSize: 11); c.alignment = .center
            c.textColor = NSColor(white: 1, alpha: lit ? 0.9 : 0.4); c.frame = NSRect(x: x, y: pad + 8, width: cellW, height: 16); v.addSubview(c)
        }
        let scr = NSScreen.main?.visibleFrame ?? .zero
        panel.contentView = v
        panel.setFrame(NSRect(x: scr.midX - w / 2, y: scr.midY - h / 2, width: w, height: h), display: true)
        panel.orderFrontRegardless()
    }
    func hide() { panel.orderOut(nil) }
}

// MARK: the engine

final class Pages: NSObject, ObservableObject, NSMenuDelegate {
    static var shared: Pages!
    @Published var current = "none"
    @Published var hotkey = (readState()["hotkey"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? DEFAULT_HOTKEY
    @Published var ring: [String] = []
    @Published var helperState = "not started"
    @Published var said = ""
    var mru: [String] = (readState()["mru"] as? [String]) ?? []
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let hud = HUD()
    var row: [String]?; var lit = 0; var releaseWatch: Timer?
    var refs: [EventHotKeyRef] = []
    var helper: Process?; var helperIn: FileHandle?; var buffer = ""
    var prefStamp: Date?

    override init() {
        super.init()
        Pages.shared = self
        ring = Pages.loadRing()
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        HoverCard.attach(to: item, autoPipe: true) { [weak self] in
            guard let self = self else { return HoverCard.Content(name: "Resolve Pages (Mantra)", what: "", state: "") }
            return HoverCard.Content(name: "Resolve Pages (Mantra)", what: "Walks the DaVinci Resolve pages like Cmd-Tab", state: self.current, stateColor: .systemTeal, lines: ["Page: " + self.current, "Ring: " + self.ring.joined(separator: " "), "Hot key: " + self.hotkey])
        }
        item.button?.toolTip = "the Resolve page; click for the ring, \(hotkey) walks it like ⌘Tab"
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, ev, _ in
            var id = EventHotKeyID(); GetEventParameter(ev, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            DispatchQueue.main.async { Pages.shared.step(id.id == 2 ? -1 : 1) }; return noErr
        }, 1, &spec, nil, nil)
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == BUNDLE {
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self?.appear() }
            }
        }
        nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == BUNDLE { self?.leave() }
        }
        // the shortcut is his only while Resolve is in front (⌥` types ` elsewhere)
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let front = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == BUNDLE
            if front { self?.bind() } else { self?.unbind() }
        }
        // a change to Resolve's page bar lands in its UI.preset: ask the helper which pages are ticked now
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.checkPrefs() }
        if resolveApp() != nil { appear() } else { item.isVisible = false }
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == BUNDLE { bind() }
    }

    static func loadRing() -> [String] {
        let chosen = readState()["ring"] as? [String]
        return ORDER.filter { chosen == nil || chosen!.contains($0) }
    }
    func saveRing(_ r: [String]) { ring = ORDER.filter { r.contains($0) }; writeState { $0["ring"] = self.ring } }
    func remember() { writeState { $0["mru"] = self.mru; $0["current"] = self.current } }
    func touch(_ p: String) { mru.removeAll { $0 == p }; mru.insert(p, at: 0); if mru.count > ORDER.count { mru.removeLast() }; remember() }
    func setPage(_ p: String) { current = p; item.button?.attributedTitle = BarWords.title(CODE[p] ?? "---") }

    // the most recent first, then the rest of the ring
    func candidates() -> [String] {
        var list: [String] = []
        if current != "none" { list.append(current) }
        for p in mru where ring.contains(p) && !list.contains(p) { list.append(p) }
        for p in ring where !list.contains(p) { list.append(p) }
        return list
    }

    // MARK: the helper

    func startHelper() {
        guard helper?.isRunning != true, resolveApp() != nil else { return }
        let p = Process(); p.executableURL = URL(fileURLWithPath: PYTHON); p.arguments = ["-u", HELPER]
        let inPipe = Pipe(), outPipe = Pipe(); p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = FileHandle.nullDevice
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData; if d.isEmpty { return }
            DispatchQueue.main.async { self?.heardData(d) }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.helper = nil; self?.helperState = "stopped"
                if resolveApp() != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 20) { self?.startHelper() } }
            }
        }
        do { try p.run(); helper = p; helperIn = inPipe.fileHandleForWriting; helperState = "starting" } catch { helperState = "could not start: \(error)" }
    }
    func stopHelper() { send("quit"); let p = helper; helper = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if p?.isRunning == true { p?.terminate() } } }
    @discardableResult func send(_ line: String) -> Bool {
        guard helper?.isRunning == true, let h = helperIn else { return false }
        h.write(Data((line + "\n").utf8)); return true
    }
    func heardData(_ d: Data) {
        buffer += String(decoding: d, as: UTF8.self)
        while let r = buffer.firstIndex(of: "\n") {
            let line = String(buffer[..<r]); buffer = String(buffer[buffer.index(after: r)...])
            heard(line)
        }
    }
    func heard(_ line: String) {
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        let cmd = parts.first ?? "", arg = parts.count > 1 ? parts[1] : ""
        switch cmd {
        case "page": helperState = "connected"; setPage(arg); if arg != "none" { touch(arg) } else { remember() }
        case "pages": writeState { $0["bar"] = arg.split(separator: ",").map(String.init) }
        case "waiting": helperState = "waiting for Resolve's API (a project loading, or External scripting not Local)"
        case "error": said = arg
        default: break
        }
    }
    func checkPrefs() {
        guard helper?.isRunning == true, let e = FileManager.default.enumerator(atPath: PREFS) else { return }
        var newest: Date?
        for case let f as String in e where f.hasSuffix("UI.preset") {
            if let m = (try? FileManager.default.attributesOfItem(atPath: PREFS + "/" + f))?[.modificationDate] as? Date, newest == nil || m > newest! { newest = m }
        }
        if let n = newest, let p = prefStamp, n > p { send("pages") }
        prefStamp = newest ?? prefStamp
    }

    // MARK: opening a page, walking the ring

    func open(_ page: String) {
        guard page != current else { return }
        if !send("open " + page) {
            guard let k = SHIFTKEY[page], let app = resolveApp() else { said = "no way to reach \(NAME[page] ?? page) without external scripting"; return }
            app.activate()
            for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(k), keyDown: down); e?.flags = .maskShift; e?.postToPid(app.processIdentifier) }
        }
        setPage(page); touch(page)
    }
    func previous() { let c = candidates(); if c.count > 1 { open(c[1]) } else { said = "only one page in the ring" } }

    var heldMods: NSEvent.ModifierFlags { carbonToCocoa(parseHotkey(hotkey)?.0 ?? UInt32(optionKey)).subtracting(.shift) }
    func held() -> Bool { let h = heldMods; return !h.isEmpty && NSEvent.modifierFlags.intersection([.control, .option, .command]).isSuperset(of: h) }
    func step(_ dir: Int) {
        if row == nil {
            let c = candidates()
            guard c.count > 1 else { said = "only \(NAME[current] ?? "one page") is in the ring"; return }
            row = c; lit = 0
            releaseWatch = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in if self?.held() == false { self?.commit() } }
        }
        lit = ((lit + dir) % row!.count + row!.count) % row!.count
        hud.show(row!, lit)
        if !held() { commit() }                          // a quick tap: already let go
    }
    func commit() {
        releaseWatch?.invalidate(); releaseWatch = nil; hud.hide()
        if let r = row { row = nil; open(r[lit]) }
    }

    func bind() {
        unbind()
        guard let (mods, key) = parseHotkey(hotkey) else { said = "\"\(hotkey)\" is not a key I know"; return }
        var ref: EventHotKeyRef?
        if RegisterEventHotKey(key, mods, EventHotKeyID(signature: 0x50414745, id: 1), GetApplicationEventTarget(), 0, &ref) == noErr, let r = ref { refs.append(r) }
        else { said = "cannot bind \(hotkey)" }
        if mods & UInt32(shiftKey) == 0, RegisterEventHotKey(key, mods | UInt32(shiftKey), EventHotKeyID(signature: 0x50414745, id: 2), GetApplicationEventTarget(), 0, &ref) == noErr, let r = ref { refs.append(r) }
    }
    func unbind() { refs.forEach { UnregisterEventHotKey($0) }; refs = [] }
    func setHotkey(_ t: String) {
        let v = t.trimmingCharacters(in: .whitespaces)
        guard v.isEmpty || parseHotkey(v) != nil else { said = "\"\(v)\" is not a key I know"; return }
        hotkey = v.isEmpty ? DEFAULT_HOTKEY : v; writeState { $0["hotkey"] = v.isEmpty ? nil : v }
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == BUNDLE { bind() }
        said = "\(hotkey) walks the pages"
    }

    func appear() { item.isVisible = true; setPage(current); startHelper() }
    func leave() { stopHelper(); commit(); item.isVisible = false; setPage("none"); helperState = "Resolve is not running" }

    // the menu-bar word's menu: the ring, the previous page
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for p in ring {
            let i = NSMenuItem(title: NAME[p] ?? p, action: #selector(pick(_:)), keyEquivalent: ""); i.target = self
            i.representedObject = p; i.state = p == current ? .on : .off; menu.addItem(i)
        }
        menu.addItem(.separator())
        let prev = NSMenuItem(title: "Previous page  (\(hotkey))", action: #selector(prevItem), keyEquivalent: ""); prev.target = self; menu.addItem(prev)
        let set = NSMenuItem(title: "Settings…", action: #selector(settings), keyEquivalent: ""); set.target = self; menu.addItem(set)
    }
    @objc func pick(_ i: NSMenuItem) { if let p = i.representedObject as? String { open(p) } }
    @objc func prevItem() { previous() }
    @objc func settings() { NSApp.activate(ignoringOtherApps: true); NSApp.windows.first { $0.title.contains("Resolve Pages") }?.makeKeyAndOrderFront(nil) }
}

struct Word: View {
    let text: String; let on: Bool; let action: () -> Void
    var body: some View {
        Text(text).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundColor(on ? GREEN : GREY)
            .padding(.horizontal, 6).padding(.vertical, 4).contentShape(Rectangle()).onTapGesture(perform: action)
    }
}

struct PagesView: View {
    @ObservedObject var p: Pages
    @State var keyText = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TopRow().padding(.horizontal, -14).padding(.top, -14)
            HStack {
                Text("RESOLVE'S PAGE").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundColor(GREY)
                Spacer()
                Text(resolveApp() == nil ? "RESOLVE IS NOT RUNNING" : (NAME[p.current] ?? p.current).uppercased())
                    .font(.system(size: 15, weight: .bold, design: .monospaced)).foregroundColor(AMBER)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("PAGES IN THE RING").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundColor(GREY)
                HStack(spacing: 0) {
                    ForEach(ORDER, id: \.self) { pg in
                        Word(text: CODE[pg]!, on: p.ring.contains(pg)) {
                            var r = p.ring; if r.contains(pg) { r.removeAll { $0 == pg } } else { r.append(pg) }; p.saveRing(r)
                        }
                    }
                }
            }
            HStack {
                Text("SHORTCUT").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundColor(GREY)
                TextField(DEFAULT_HOTKEY, text: $keyText).textFieldStyle(.roundedBorder).frame(width: 150).onSubmit { p.setHotkey(keyText) }
                Word(text: "SET", on: false) { p.setHotkey(keyText) }
                Word(text: "PREVIOUS PAGE NOW", on: false) { p.previous() }
            }
            Text("Helper: \(p.helperState)").font(.system(size: 11, design: .monospaced)).foregroundColor(GREY).fixedSize(horizontal: false, vertical: true)
            if !p.said.isEmpty { Text(p.said).font(.system(size: 11, design: .monospaced)).foregroundColor(GREY).fixedSize(horizontal: false, vertical: true) }
            Text("While Resolve is in front: hold ⌥ and tap ` to walk the ring (⇧ walks back), let go to open; a quick tap returns to the last page.")
                .font(.system(size: 11)).foregroundColor(GREY).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Text("v\(VERSION)").font(.system(size: 11, design: .monospaced)).foregroundColor(GREY).onTapGesture { NSWorkspace.shared.open(URL(string: RELEASES)!) } }
        }
        .padding(.horizontal, 24).padding(.top, 10).frame(width: 520)
        // v2: the first row sits in the hidden title bar, beside the traffic lights; the title bar's height left below is the bottom margin
        .ignoresSafeArea(.container, edges: .top)
        .frame(maxHeight: .infinity, alignment: .top).background(INK.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear { keyText = p.hotkey }
    }
}

/// ON OFF … name … TOP ✕ (MANTRA_MANIFEST swift-apps.md, "The first row of every app"; as MANTRA_SOUND_RECORDER's TopRow)
struct TopRow: View {
    @AppStorage("onTop") private var onTop = false
    var body: some View {
        ZStack {
            (Text("Resolve").fontWeight(.bold) + Text(" Pages").fontWeight(.regular))
                .font(.system(size: 15)).foregroundColor(.white)
            HStack(spacing: 10) {
                Spacer().frame(width: 64)                   // the traffic lights
                Text("ON").foregroundColor(GREEN)
                Text("OFF").foregroundColor(GREY)
                    .contentShape(Rectangle()).onTapGesture { NSApp.terminate(nil) }
                    .axButton("Off", id: "off") { DispatchQueue.main.async { NSApp.terminate(nil) } }
                    .help("Quits Resolve Pages: its helper stops, the menu-bar word and the shortcut go")
                Spacer()
                Text("TOP").foregroundColor(onTop ? GREEN : GREY)
                    .contentShape(Rectangle()).onTapGesture { onTop.toggle(); TopRow.float(onTop) }
                    .axButton("Top", id: "top", value: onTop ? "on" : "off") { onTop.toggle(); TopRow.float(onTop) }
                    .help("Always on top: green, the window stays above every other window")
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundColor(GREY)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
                    .onTapGesture { NSApp.keyWindow?.performClose(nil) }
                    .axButton("Close window", id: "close") { (NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible })?.performClose(nil) }
            }
            .font(.system(size: 12, weight: .bold, design: .monospaced))
        }
        .frame(height: 30)
        .onAppear { DispatchQueue.main.async { TopRow.float(onTop) } }
    }
    static func float(_ on: Bool) {
        for w in NSApp.windows where w.title.hasPrefix("Resolve Pages") { w.level = on ? .floating : .normal }
    }
}

extension View {
    func axButton(_ label: String, id: String, value: String? = nil, _ action: @escaping () -> Void) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
            .accessibilityValue(value ?? "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
    }
}

// made after launch: a status item needs a running NSApplication (UHD_HD_DISPLAY LESSONS 1)
let PAGES = Pages()

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        _ = PAGES
        DispatchQueue.main.async { TopRow.float(UserDefaults.standard.bool(forKey: "onTop")) }   // v2: TOP applied at launch
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ n: Notification) { PAGES.stopHelper() }
}

@main struct ResolvePages: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    init() {   // tests/bar_colour_test.py: answers and leaves before the app starts
        if CommandLine.arguments.contains("--print-bar-colour") { print(BarWords.drawnColour()); exit(0) }
    }
    var body: some Scene {
        WindowGroup("Resolve Pages (Mantra)") { PagesView(p: PAGES) }
            .windowStyle(.hiddenTitleBar).windowResizability(.contentSize)
    }
}
