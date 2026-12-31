// June overlay: hold Option+Space to talk. Orb + live words + on-screen markers. Brain lives in server.py.
import AppKit
import AVFoundation
import Carbon
import Combine
import Security
import ServiceManagement
import ScreenCaptureKit
import SwiftUI

let api = "http://127.0.0.1:" + (ProcessInfo.processInfo.environment["JUNE_PORT"] ?? "5790")
let wavURL = URL(fileURLWithPath: NSTemporaryDirectory() + "june.wav")
let shotPath = NSTemporaryDirectory() + "june_shot.png"
// Built from source (install.sh) the app runs out of the repo and launchd starts server.py.
// Downloaded (build_dmg.sh) everything is inside the app, which starts the server itself.
let repoDir = Bundle.main.object(forInfoDictionaryKey: "JuneDir") as? String
let bundled = repoDir == nil
let appDir = repoDir ?? Bundle.main.resourcePath!
let dataDir = repoDir ?? ProcessInfo.processInfo.environment["JUNE_DATA"] ?? NSHomeDirectory() + "/Library/Application Support/June"

enum Keychain {  // the API key never goes into a file
    static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "June", kSecAttrAccount: "anthropic"]
    static func read() -> String {
        var q = query; q[kSecReturnData] = true
        var out: CFTypeRef?
        SecItemCopyMatching(q as CFDictionary, &out)
        return (out as? Data).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
    static func save(_ key: String) {
        SecItemDelete(query as CFDictionary)
        var q = query; q[kSecValueData] = Data(key.utf8)
        if !key.isEmpty { SecItemAdd(q as CFDictionary, nil) }
    }
}

func claudeInstalled() -> Bool {
    [NSHomeDirectory() + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        .contains { FileManager.default.isExecutableFile(atPath: $0) }
}
let startSound = NSSound(contentsOfFile: appDir + "/sounds/start.wav", byReference: true)
let stopSound = NSSound(contentsOfFile: appDir + "/sounds/stop.wav", byReference: true)

struct Job: Identifiable { let id, title, step: String }
struct Mark: Identifiable { let id = UUID(); let x, y: CGFloat; let label: String }
enum Phase { case idle, listening, thinking, answer, typing }

final class Model: ObservableObject {
    @Published var phase = Phase.idle
    @Published var heard = ""
    @Published var text = ""      // words revealed so far
    @Published var full = ""      // the same plus what's still coming, so the box is sized once per sentence
    @Published var level: CGFloat = 0
    @Published var marks: [Mark] = []
    @Published var tasks: [Job] = []
    @Published var hovering = false
    @Published var speaking = false
    @Published var draft = ""
    var send: () -> Void = {}
    var cancel: () -> Void = {}
    @Published var long = false   // some task has run long enough to show in the corner
}

// MARK: views

struct Bloom: Shape {  // circle that sprouts petals: the thinking animation
    var depth: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY), R = min(r.width, r.height) / 2
        for i in 0...180 {
            let a = CGFloat(i) / 180 * 2 * .pi
            let k = R * (1 - depth * (1 - abs(cos(a * 3))))  // six petals
            let pt = CGPoint(x: c.x + cos(a) * k, y: c.y + sin(a) * k)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
}

// The angle is added up frame by frame. Using clock time x speed made it leap whenever the speed changed.
final class Spin {
    var angle = 0.0, turn = 0.0, speed = 0.8
    private var last = 0.0
    func step(_ now: Double, speed target: Double, turning: Bool) {
        let dt = min(max(now - last, 0), 0.05); last = now
        speed += (target - speed) * min(1, dt * 3)  // ease into the new speed
        angle += speed * dt
        if turning { turn += 1.0 * dt }
    }
}

struct Orb: View {
    @State private var spin = Spin()
    @ObservedObject var m: Model
    var busy = false  // corner indicator: spin and breathe
    var paused = false
    var body: some View {
        TimelineView(.animation(paused: paused)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let talking = m.speaking && !busy
            let working = busy || m.phase == .thinking
            let _ = spin.step(t, speed: working ? 1.8 : talking ? 2.0 : 0.8, turning: working)
            let swirl: CGFloat = working || talking ? 13 : 9
            // talking: two mixed waves so it bounces like a voice instead of a metronome
            let pulse: CGFloat = m.phase == .listening ? 1 + m.level * 0.45
                : talking ? 1 + 0.2 * abs(sin(t * 9) * sin(t * 3.7 + 1))
                : working ? 1 + 0.16 * sin(t * 5) : 1 + 0.06 * sin(t * 3)
            ZStack {
                ForEach(0..<3) { i in
                    let a = spin.angle + Double(i) * 2.1
                    Circle()
                        .fill([Color(red: 1, green: 0.62, blue: 0.2), Color(red: 1, green: 0.3, blue: 0.45),
                               Color(red: 0.55, green: 0.35, blue: 1)][i])
                        .frame(width: 30, height: 30)
                        .offset(x: cos(a) * swirl, y: sin(a * 1.3) * swirl)
                        .blur(radius: 7)
                }
                Circle().fill(.white.opacity(0.85)).frame(width: 10, height: 10).blur(radius: 3)
            }
            .frame(width: 52, height: 52)
            // working: the orb opens into petals, folds back, and turns
            .clipShape(Bloom(depth: working ? 0.3 + 0.3 * sin(t * 4) : 0))
            .rotationEffect(.radians(spin.turn))
            .scaleEffect(pulse)
            .shadow(color: Color(red: 1, green: 0.45, blue: 0.3).opacity(0.6), radius: 12)
        }
    }
}

struct Bar: View {
    @ObservedObject var m: Model
    @Environment(\.colorScheme) var scheme
    var ink: Color { scheme == .dark ? .white : .black }
    var paper: Color { scheme == .dark ? .black : .white }
    @FocusState private var typingFocus: Bool
    var status: String {
        switch m.phase {
        case .listening: return m.heard.isEmpty ? "Listening…" : m.heard
        case .thinking: return m.heard.isEmpty ? "…" : m.heard
        default: return m.heard
        }
    }
    var shown: String { m.text }  // only what has been said, so the box grows as June speaks
    var width: CGFloat {  // hug the words, in 40pt steps so live speech doesn't make it jitter
        if m.phase == .typing { return 420 }
        func w(_ s: String, _ size: CGFloat) -> CGFloat {
            (s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium)]).width
        }
        return min(420, max(220, ceil((max(w(status, 13), w(shown, 16)) + 100) / 40) * 40))
    }
    var words: AttributedString {  // words not spoken yet hold their place, invisibly
        var a = AttributedString(shown)
        a.foregroundColor = ink
        let from = a.index(a.startIndex, offsetByCharacters: min(m.text.count, shown.count))
        a[from..<a.endIndex].foregroundColor = .clear
        return a
    }
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Orb(m: m, paused: m.phase == .idle)
                .transaction { $0.animation = nil }
            VStack(alignment: .leading, spacing: 6) {
                if m.phase == .typing {
                    TextField("Type to June, Return to send", text: $m.draft)
                        .textFieldStyle(.plain).font(.system(size: 16)).foregroundStyle(ink)
                        .focused($typingFocus)
                        .onSubmit { m.send() }
                        .onExitCommand { m.cancel() }
                        .onAppear { DispatchQueue.main.async { typingFocus = true } }
                } else {
                Text(status).font(.system(size: 13, weight: .medium)).foregroundStyle(ink.opacity(0.55))
                    .lineLimit(3).truncationMode(.head)
                if !m.text.isEmpty {
                    Text(words).font(.system(size: 16))
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                        .animation(.easeOut(duration: 0.3), value: m.text)
                        .transition(.opacity)
                }
                }
            }
            .frame(width: width - 94, alignment: .leading)
            .padding(.top, 6)
        }
        .padding(14)
        .frame(width: width, alignment: .leading)
        .background(ZStack {
            RoundedRectangle(cornerRadius: 26).fill(paper.opacity(scheme == .dark ? 0.82 : 0.96))
            RoundedRectangle(cornerRadius: 26).fill(RadialGradient(
                colors: [Color(red: 1, green: 0.5, blue: 0.3).opacity(0.18),
                         Color(red: 0.85, green: 0.3, blue: 0.6).opacity(0.08), .clear],
                center: UnitPoint(x: 0.07, y: 0.3), startRadius: 0, endRadius: 320))
        })
        .overlay(RoundedRectangle(cornerRadius: 26).stroke(ink.opacity(0.1)))
        .clipShape(RoundedRectangle(cornerRadius: 26))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .animation(width < 420 ? .spring(response: 0.38, dampingFraction: 0.9) : nil, value: width)  // new lines snap
        .compositingGroup()
        .opacity(m.phase == .idle ? 0 : 1)
        .offset(y: m.phase == .idle ? 10 : 0)
        .animation(.easeInOut(duration: 0.22), value: m.phase == .idle)
    }
}

struct Corner: View {  // bottom-left: what's running while the main bar is away
    @ObservedObject var m: Model
    @Environment(\.colorScheme) var scheme
    var ink: Color { scheme == .dark ? .white : .black }
    var paper: Color { scheme == .dark ? .black : .white }
    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Orb(m: m, busy: true, paused: !(m.phase == .idle && m.long)).scaleEffect(0.75).frame(width: 40, height: 40)
            if m.hovering {  // to the right of the orb: only what June is doing
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(m.tasks) { j in
                        Text(j.step + "\u{2026}").font(.system(size: 13, weight: .medium)).foregroundStyle(ink)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 16).fill(paper.opacity(0.92)))
            }
        }
        .padding(12)
        .frame(width: 360, height: 420, alignment: .bottomLeading)
        .opacity(m.phase == .idle && m.long ? 1 : 0)
    }
}

struct Marks: View {
    @ObservedObject var m: Model
    var body: some View {
        GeometryReader { g in
            ForEach(m.marks) { k in
                VStack(spacing: 6) {
                    Circle().stroke(Color(red: 1, green: 0.5, blue: 0.3), lineWidth: 4)
                        .frame(width: 56, height: 56)
                        .shadow(color: .orange, radius: 8)
                    if !k.label.isEmpty {
                        Text(k.label).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(Color(red: 0.9, green: 0.35, blue: 0.3)))
                    }
                }
                .position(x: k.x * g.size.width, y: k.y * g.size.height + 14)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: settings (saved to settings.json, which server.py reads too)

// code -1 means modifier keys alone (mods = left/right device bits); otherwise a normal key plus Carbon modifiers.
struct Shortcut: Codable, Equatable { var code: Int; var mods: Int; var label: String }

let deviceBits: [(Int, String)] = [(0x1, "Left Control"), (0x2000, "Right Control"), (0x20, "Left Option"), (0x40, "Right Option"),
                                   (0x2, "Left Shift"), (0x4, "Right Shift"), (0x8, "Left Command"), (0x10, "Right Command"),
                                   (0x800000, "Fn")]
let deviceMask = deviceBits.reduce(0) { $0 | $1.0 }

struct Prefs: Codable, Equatable {
    var voice = "af_heart", model = "sonnet", effort = "low"
    var name = NSFullUserName().components(separatedBy: " ").first ?? "", memory_dir = "", email_accounts = "", never_accounts = "", briefing_extra = ""
    var speed = 1.2, volume = 1.0, hold = 0.4, linger = 5.0
    var idle_minutes = 15
    var talk = Shortcut(code: -1, mods: 0x20, label: "Left Option")
    var type = Shortcut(code: Int(kVK_Space), mods: optionKey, label: "Option + Space")
    var setup_done = false
    var theme = "auto"
    var morning = true, checks = false, greet = true, sounds = true, screenshot = true, double_tap = true
}

let prefsURL = URL(fileURLWithPath: dataDir + "/settings.json")

final class Store: ObservableObject {
    static let shared = Store()
    @Published var p: Prefs { didSet { try? JSONEncoder().encode(p).write(to: prefsURL) } }
    init() {
        var saved = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(Prefs()))) as? [String: Any] ?? [:]
        if let d = try? Data(contentsOf: prefsURL), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            saved.merge(j) { _, new in new }  // missing keys keep their defaults
        }
        p = (try? JSONDecoder().decode(Prefs.self, from: JSONSerialization.data(withJSONObject: saved))) ?? Prefs()
    }
}

// The key goes to the Keychain through `security`, fed on stdin so it never shows in the process list.
func saveAPIKey(_ key: String) {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    p.arguments = ["-i"]
    p.standardInput = pipe
    p.standardOutput = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return }
    let clean = key.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    let cmd = clean.isEmpty ? "delete-generic-password -s June -a anthropic\n"
        : "add-generic-password -U -s June -a anthropic -w \(clean)\n"
    pipe.fileHandleForWriting.write(Data(cmd.utf8))
    try? pipe.fileHandleForWriting.close()
}

final class Recorder: ObservableObject {
    static let shared = Recorder()
    @Published var active: String?   // which shortcut is being recorded
    private var monitor: Any?
    private var held = 0

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil; active = nil; held = 0
    }

    func start(_ name: String, modifiersAlone: Bool, done: @escaping (Shortcut) -> Void) {
        stop()
        active = name
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in
            guard let self else { return e }
            let flags = e.modifierFlags
            if e.type == .flagsChanged {
                let now = Int(flags.rawValue) & deviceMask
                if now & self.held == self.held && now != 0 { self.held = now }  // still adding keys
                else if self.held != 0 && modifiersAlone {  // first release: that was the shortcut
                    let label = deviceBits.filter { self.held & $0.0 != 0 }.map { $0.1 }.joined(separator: " + ")
                    done(Shortcut(code: -1, mods: self.held, label: label)); self.stop()
                } else if now == 0 { self.held = 0 }
                return nil
            }
            if Int(e.keyCode) == kVK_Escape { self.stop(); return nil }
            var mods = 0, names: [String] = []
            for (flag, carbon, word) in [(NSEvent.ModifierFlags.control, controlKey, "Control"), (.option, optionKey, "Option"),
                                         (.shift, shiftKey, "Shift"), (.command, cmdKey, "Command")] where flags.contains(flag) {
                mods |= carbon; names.append(word)
            }
            let scalar = e.charactersIgnoringModifiers?.unicodeScalars.first?.value ?? 0
            let fkey = scalar >= 0xF704 && scalar <= 0xF717  // F1...F20
            if mods & (controlKey | optionKey | cmdKey) == 0 && !fkey { NSSound.beep(); return nil }  // would eat normal typing
            let key = fkey ? "F\(scalar - 0xF703)" : Int(e.keyCode) == kVK_Space ? "Space"
                : (e.charactersIgnoringModifiers ?? "?").uppercased()
            done(Shortcut(code: Int(e.keyCode), mods: mods, label: (names + [key]).joined(separator: " + ")))
            self.stop()
            return nil
        }
    }
}

struct ShortcutRow: View {
    let title: String
    let modifiersAlone: Bool
    @Binding var value: Shortcut
    @ObservedObject var rec = Recorder.shared
    var body: some View {
        LabeledContent(title) {
            Button(rec.active == title ? "Press keys (Esc to cancel)" : value.label) {
                rec.start(title, modifiersAlone: modifiersAlone) { value = $0 }
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var store = Store.shared
    @State private var key = bundled ? Keychain.read() : ""
    var saveKey: (String) -> Void = { _ in }
    @State private var apiKey = ""
    @State private var keyNote = "Leave empty to use your own Claude Code sign-in."
    var body: some View {
        Form {
            if bundled {
                Section("Claude") {
                    if !claudeInstalled() {
                        Link("Step 1: install Claude Code", destination: URL(string: "https://claude.com/claude-code")!)
                    }
                    SecureField("Anthropic API key", text: $key)
                    Button("Save key") { saveKey(key.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    Link("Get a key (billed by use)", destination: URL(string: "https://console.anthropic.com/settings/keys")!)
                }
            }
            Section("You") {
                TextField("Your name", text: $store.p.name)
                TextField("Notes folder (optional)", text: $store.p.memory_dir, prompt: Text("~/Documents/notes"))
                TextField("Gmail to check", text: $store.p.email_accounts, prompt: Text("you@gmail.com, work@..."))
                TextField("Gmail to never open", text: $store.p.never_accounts)
                TextField("Also in my briefing", text: $store.p.briefing_extra, axis: .vertical)
            }
            Section("Look") {
                Picker("Pop-up box", selection: $store.p.theme) {
                    Text("Match my Mac").tag("auto"); Text("Light").tag("light"); Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
            }
            Section("Voice") {
                Picker("Voice", selection: $store.p.voice) {
                    ForEach([("Heart", "af_heart"), ("Bella", "af_bella"), ("Sarah", "af_sarah"), ("Michael", "am_michael"),
                             ("Adam", "am_adam"), ("Emma (British)", "bf_emma"), ("George (British)", "bm_george")], id: \.1) {
                        Text($0.0).tag($0.1)
                    }
                }
                Slider(value: $store.p.speed, in: 0.8...1.6) { Text(String(format: "Speed %.1fx", store.p.speed)) }
                Slider(value: $store.p.volume, in: 0...1) { Text("Volume") }
                Toggle("Talk key sounds", isOn: $store.p.sounds)
            }
            Section("Brain") {
                SecureField("Anthropic API key (optional)", text: $apiKey)
                    .onSubmit { saveAPIKey(apiKey); keyNote = apiKey.isEmpty ? "Key removed." : "Key saved in your Keychain."; apiKey = "" }
                Text("\(keyNote) Press Return to save.").font(.caption).foregroundStyle(.secondary)
                Picker("Model", selection: $store.p.model) {
                    Text("Haiku (fastest)").tag("haiku"); Text("Sonnet").tag("sonnet"); Text("Opus (smartest)").tag("opus")
                }
                Picker("Thinking", selection: $store.p.effort) {
                    Text("Low").tag("low"); Text("Medium").tag("medium"); Text("High").tag("high")
                }
                Picker("Start a fresh chat after", selection: $store.p.idle_minutes) {
                    ForEach([5, 15, 30, 60], id: \.self) { Text("\($0) minutes quiet").tag($0) }
                    Text("Only each new day").tag(0)
                }
            }
            Section("Controls") {
                ShortcutRow(title: "Hold to talk", modifiersAlone: true, value: $store.p.talk)
                ShortcutRow(title: "Tap to type", modifiersAlone: false, value: $store.p.type)
                Slider(value: $store.p.hold, in: 0.15...1) { Text(String(format: "Hold delay %.2fs", store.p.hold)) }
                Toggle("Double tap the talk key to cancel", isOn: $store.p.double_tap)
                Toggle("Let June see my screen", isOn: $store.p.screenshot)
                Slider(value: $store.p.linger, in: 2...20) { Text(String(format: "Answer stays %.0fs", store.p.linger)) }
            }
            Section("On its own") {
                Toggle("Offer a morning briefing", isOn: $store.p.morning)
                Toggle("Check email and calendar during the day", isOn: $store.p.checks)
                Toggle("Say hello after a restart", isOn: $store.p.greet)
            }
            if bundled { Button("Quit June") { NSApp.terminate(nil) } }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 640)
    }
}

// MARK: first-launch setup (downloaded app only)

struct SetupView: View {
    @ObservedObject var m: Model
    @ObservedObject var store = Store.shared
    @State private var key = Keychain.read()
    @State private var mic = false
    @State private var screen = false
    @State private var claude = false
    let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var saveKey: (String) -> Void = { _ in }
    var finish: () -> Void = {}

    func refresh() {
        mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        screen = CGPreflightScreenCaptureAccess()
        claude = claudeInstalled()
    }

    func row<C: View>(_ done: Bool, _ title: String, @ViewBuilder _ action: () -> C) -> some View {
        HStack {
            Group {
                if done { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                else { ProgressView().controlSize(.small) }  // spins while it waits for them
            }
            .frame(width: 18, height: 18)
            Text(title)
            Spacer()
            if !done { action() }
        }
    }

    func openPrivacy(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane)!)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52)
                VStack(alignment: .leading) {
                    Text("Welcome to June").font(.title2.bold())
                    Text("Allow these first to use June.").foregroundStyle(.secondary)
                }
            }
            HStack {
                Text("Name:")
                TextField("Your name", text: $store.p.name).labelsHidden()
            }
            row(mic, "Microphone") {
                Button("Allow") {
                    if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                        AVCaptureDevice.requestAccess(for: .audio) { _ in }
                    } else { openPrivacy("Privacy_Microphone") }
                }
            }
            row(screen, "See your screen (optional)") {
                Button("Allow") { if !CGRequestScreenCaptureAccess() { openPrivacy("Privacy_ScreenCapture") } }
            }
            row(claude, "Claude Code") {
                Link("Install", destination: URL(string: "https://claude.com/claude-code")!)
            }
            row(!key.isEmpty && key == Keychain.read(), "Anthropic API key") {
                Link("Get one", destination: URL(string: "https://console.anthropic.com/settings/keys")!)
            }
            HStack {
                SecureField("Paste your key", text: $key)
                Button("Save") { key = key.trimmingCharacters(in: .whitespacesAndNewlines); saveKey(key) }
            }
            if m.phase == .thinking { Text(m.heard).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Start using June") { finish() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!mic || !claude || Keychain.read().isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { refresh() }
        .onReceive(tick) { _ in refresh() }
    }
}

// MARK: app

final class TypingPanel: NSPanel { override var canBecomeKey: Bool { true } }

final class App: NSObject, NSApplicationDelegate {
    let m = Model()
    var panel: NSPanel!
    var marksWin: NSWindow!
    var corner: NSPanel!
    var hoverTimer: Timer?
    var partialBusy = false
    var keySince: Date?
    var lastTap = Date.distantPast
    var keyTalking = false
    var quietSince = Date()   // when the last spoken sentence finished showing
    var taskStart: [String: Date] = [:]
    var partialAt = Date()
    var recorder: AVAudioRecorder?
    var meter: Timer?
    var started = Date()
    var hideWork: DispatchWorkItem?
    var bag: AnyCancellable?
    var keyBag: AnyCancellable?
    var themeBag: AnyCancellable?
    var hotKeys: [EventHotKeyRef] = []
    var turn = 0
    var connected = false
    var screenIndex = 0
    var shot: Task<Void, Never>?
    var settingsWin: NSWindow?
    var setupWin: NSWindow?
    var server: Process?
    var statusItem: NSStatusItem!
    var prefs: Prefs { Store.shared.p }
    // word reveal
    var spoken = ""
    var words: [Substring] = []
    var wordStart = Date()
    var wordDur = 1.0
    var env: [Double] = []
    var revealTimer: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        let screen = NSScreen.main!.frame
        panel = TypingPanel(contentRect: NSRect(x: NSScreen.main!.visibleFrame.minX, y: aboveDock(NSScreen.main!), width: 580, height: 360),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        configure(panel)
        let host = NSHostingView(rootView: VStack(alignment: .leading) { Spacer(); Bar(m: m) }.padding(.leading, 10).frame(width: 580, height: 360, alignment: .leading))
        host.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(clicked)))
        panel.contentView = host
        panel.orderFrontRegardless()
        bag = m.$phase.sink { [weak self] in self?.panel.ignoresMouseEvents = $0 != .answer && $0 != .typing }
        // nil follows the Mac's light or dark mode
        themeBag = Store.shared.$p.map(\.theme).removeDuplicates().sink { [weak self] theme in
            let look = theme == "auto" ? nil : NSAppearance(named: theme == "light" ? .aqua : .darkAqua)
            self?.panel.appearance = look
            DispatchQueue.main.async { self?.corner?.appearance = look }
        }
        m.send = { [weak self] in self?.sendDraft() }
        m.cancel = { [weak self] in self?.dismiss() }

        marksWin = NSWindow(contentRect: screen, styleMask: .borderless, backing: .buffered, defer: false)
        configure(marksWin)
        marksWin.ignoresMouseEvents = true
        marksWin.contentView = NSHostingView(rootView: Marks(m: m))
        marksWin.orderFrontRegardless()

        corner = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        configure(corner)
        corner.appearance = panel.appearance
        corner.ignoresMouseEvents = true  // never blocks clicks; hover is read from the mouse position
        corner.contentView = NSHostingView(rootView: Corner(m: m))
        placeCorner()
        corner.orderFrontRegardless()
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in self?.hover() }

        // menu bar: the orb in one color, so it matches light and dark bars
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            for (x, y) in [(5.8, 11.2), (12.2, 11.2), (9.0, 5.6)] {  // the three blobs
                NSBezierPath(ovalIn: NSRect(x: x - 3.9, y: y - 3.9, width: 7.8, height: 7.8)).fill()
            }
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: NSRect(x: 7, y: 7.4, width: 4, height: 4)).fill()  // the bright core
            return true
        }
        icon.isTemplate = true
        statusItem.button?.image = icon
        statusItem.button?.toolTip = "June Settings"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(showSettings)

        registerHotKey()
        watchTalkKey()
        listen()
        if bundled {
            if ProcessInfo.processInfo.environment["JUNE_DATA"] == nil { try? SMAppService.mainApp.register() }  // start at login (not in test runs)
            Task { @MainActor in
                if !prefs.setup_done { showSetup() }
                await downloadModels()
                startServer()
            }
        }
        Task { @MainActor in await firstHello() }

        // morning briefing on first open of the day (server.py ignores repeats)
        let brief: (Notification) -> Void = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { self?.post("/brief", ["kind": "morning"]) }  // let wifi reconnect
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"),
                                                            object: nil, queue: .main, using: brief)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main, using: brief)
        brief(Notification(name: NSWorkspace.didWakeNotification))  // also after a restart
    }

    // opening June again (Finder, Spotlight, Launchpad) shows Settings
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if bundled && !prefs.setup_done { showSetup() } else { showSettings() }
        return false
    }

    @objc func showSettings() {
        if settingsWin == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(saveKey: { [weak self] key in
                Keychain.save(key); self?.startServer()
            })))
            w.title = "June Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWin = w
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                Recorder.shared.stop()
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWin?.makeKeyAndOrderFront(nil)
    }

    // ask for what's missing, one at a time, then say hello. Granting screen access may relaunch the app.
    @MainActor func firstHello() async {
        if bundled && !prefs.setup_done { return }
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            for _ in 0..<60 where !CGPreflightScreenCaptureAccess() { try? await Task.sleep(nanoseconds: 1_000_000_000) }
        }
        while !connected { try? await Task.sleep(nanoseconds: 500_000_000) }  // server still loading the voice
        post("/hello")
    }

    @MainActor func downloadModels() async {
        let k = "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/"
        let files = [("ggml-small.en-q5_1.bin", "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/"),
                     ("kokoro-v1.0.int8.onnx", k), ("voices-v1.0.bin", k)]
        let dir = URL(fileURLWithPath: dataDir + "/models")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (i, (name, base)) in files.enumerated() {
            let dest = dir.appendingPathComponent(name)
            while !FileManager.default.fileExists(atPath: dest.path) {
                m.heard = "Downloading my voice, \(i + 1) of \(files.count). First time only."
                m.phase = .thinking
                if let (tmp, r) = try? await URLSession.shared.download(from: URL(string: base + name)!),
                   (r as? HTTPURLResponse)?.statusCode == 200 {
                    try? FileManager.default.moveItem(at: tmp, to: dest)
                } else {
                    m.heard = "Download failed. Trying again."
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                }
            }
        }
        if m.phase == .thinking { dismiss() }
    }

    func startServer() {
        server?.terminate()
        server?.waitUntilExit()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: appDir + "/python/bin/python3.13")
        p.arguments = ["-B", "-I", appDir + "/server.py"]  // -B: never write into the signed app
        var env = ProcessInfo.processInfo.environment
        env["JUNE_DATA"] = dataDir
        env["JUNE_WHISPER"] = appDir + "/whisper-server"
        let key = Keychain.read()
        if !key.isEmpty { env["ANTHROPIC_API_KEY"] = key }
        p.environment = env
        try? p.run()
        server = p
    }

    func applicationWillTerminate(_ n: Notification) { server?.terminate() }

    func showSetup() {
        let view = SetupView(m: m, saveKey: { [weak self] key in
            Keychain.save(key); self?.startServer()
        }, finish: { [weak self] in
            Store.shared.p.setup_done = true
            self?.setupWin?.close()
            Task { @MainActor in await self?.firstHello() }
        })
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = "June Setup"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        setupWin = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func configure(_ w: NSWindow) {
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = .statusBar
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        w.sharingType = .none  // keep June out of screenshots
    }

    func place() {  // open on the screen under the mouse
        let mouse = NSEvent.mouseLocation
        screenIndex = NSScreen.screens.firstIndex { NSMouseInRect(mouse, $0.frame, false) } ?? 0
        let f = NSScreen.screens[screenIndex].frame
        let v = NSScreen.screens[screenIndex].visibleFrame
        panel.setFrame(NSRect(x: v.minX, y: aboveDock(NSScreen.screens[screenIndex]), width: 580, height: 360), display: true)
        marksWin.setFrame(f, display: true)
        placeCorner()
    }

    func aboveDock(_ s: NSScreen) -> CGFloat { max(s.visibleFrame.minY, s.frame.minY + 100) + 12 }

    func placeCorner() {
        let s = NSScreen.screens.indices.contains(screenIndex) ? NSScreen.screens[screenIndex] : NSScreen.screens[0]
        corner.setFrameOrigin(NSPoint(x: s.visibleFrame.minX, y: aboveDock(s)))
    }

    func hover() {
        let long = taskStart.values.contains { Date().timeIntervalSince($0) > 6 }
        if long != m.long { m.long = long }
        // also tuck away after a progress line ("Checking...") once it's been said
        let saidIt = m.phase == .answer && revealTimer?.isValid != true && Date().timeIntervalSince(quietSince) > 1.5
        if long && (m.phase == .thinking || saidIt) { dismiss() }
        let p = NSEvent.mouseLocation, o = corner.frame.origin
        let w: CGFloat = m.hovering ? 360 : 80
        let h: CGFloat = m.hovering ? 60 + CGFloat(m.tasks.count) * 24 : 80
        let inside = m.long && m.phase == .idle && NSRect(x: o.x, y: o.y, width: w, height: h).contains(p)
        if inside != m.hovering { m.hovering = inside }
    }

    @objc func clicked() { if m.phase != .typing { dismiss() } }

    func startTyping() {
        m.draft = ""; m.phase = .typing
        panel.makeKeyAndOrderFront(nil)
    }

    func releaseKeyboard() {  // hand typing back to whatever app they were in
        if panel.isKeyWindow { panel.orderOut(nil); panel.orderFrontRegardless() }
    }

    func sendDraft() {
        let text = m.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { dismiss(); return }
        releaseKeyboard()
        m.heard = text; m.text = ""; spoken = ""; words = []; m.phase = .thinking
        post("/ask", ["text": text, "shot": shotPath])
    }

    @objc func dismiss() {
        if m.phase == .typing { releaseKeyboard() }
        m.speaking = false
        m.phase = .idle; m.marks = []
        revealTimer?.invalidate()
    }

    func hide(after s: Double) {
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.dismiss() }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }

    func post(_ path: String, _ body: [String: Any] = [:]) {
        var r = URLRequest(url: URL(string: api + path)!)
        r.httpMethod = "POST"
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: r).resume()
    }

    // MARK: hotkey

    func registerHotKey() {
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, ctx in
            let me = Unmanaged<App>.fromOpaque(ctx!).takeUnretainedValue()
            GetEventKind(event) == UInt32(kEventHotKeyPressed) ? me.down() : me.up()
            return noErr
        }, 2, &types, Unmanaged.passUnretained(self).toOpaque(), nil)
        // re-register whenever a shortcut changes, and let go of them while a new one is being recorded
        keyBag = Store.shared.$p.map { [$0.talk, $0.type] }.removeDuplicates()
            .combineLatest(Recorder.shared.$active.map { $0 != nil }.removeDuplicates())
            .sink { [weak self] keys, recording in
                guard let self else { return }
                self.hotKeys.forEach { UnregisterEventHotKey($0) }
                self.hotKeys = []
                if recording { return }
                for (i, k) in keys.enumerated() where k.code >= 0 {
                    var ref: EventHotKeyRef?
                    RegisterEventHotKey(UInt32(k.code), UInt32(k.mods), EventHotKeyID(signature: 0x46524459, id: UInt32(i + 1)),
                                        GetApplicationEventTarget(), 0, &ref)
                    if let ref { self.hotKeys.append(ref) }
                }
            }
    }

    // one-finger talk: hold the key right of the space bar, or the left arrow. It only counts after 0.4s, so moving the cursor still works.
    func watchTalkKey() {
        Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            guard let self else { return }
            // modifier flags need no permission (reading key codes does)
            let talk = self.prefs.talk
            let held = talk.code < 0 && Recorder.shared.active == nil
                && Int(CGEventSource.flagsState(.combinedSessionState).rawValue) & deviceMask == talk.mods
            if !held {
                // two quick taps of left Option: stop whatever June is doing
                if let since = self.keySince, !self.keyTalking, self.prefs.double_tap, Date().timeIntervalSince(since) < 0.3 {
                    if Date().timeIntervalSince(self.lastTap) < 0.5 {
                        self.lastTap = .distantPast
                        self.post("/cancel"); self.dismiss()
                    } else { self.lastTap = Date() }
                }
                self.keySince = nil
                if self.keyTalking { self.keyTalking = false; self.up() }
            } else if self.keySince == nil {
                self.keySince = Date()
            } else if !self.keyTalking && Date().timeIntervalSince(self.keySince!) > self.prefs.hold {
                self.keyTalking = true
                NSLog("talk key down")
                self.down()
            }
        }
    }

    func down() {
        guard recorder == nil else { return }
        hideWork?.cancel()
        post("/stop")
        releaseKeyboard()
        place()
        captureScreen()
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
                                       AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16]
        recorder = try? AVAudioRecorder(url: wavURL, settings: settings)
        recorder?.isMeteringEnabled = true
        recorder?.record()
        started = Date()
        meter = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
            guard let self, let r = self.recorder else { return }
            r.updateMeters()
            let db = CGFloat(r.averagePower(forChannel: 0))
            self.m.level = self.m.level * 0.6 + max(0, (db + 50) / 50) * 0.4
            self.livePartial()
        }
        revealTimer?.invalidate()
        spoken = ""; words = []
        m.speaking = false
        m.marks = []; m.heard = ""; m.text = ""; m.level = 0
        m.phase = .listening
        stopSound?.stop(); startSound?.stop(); if prefs.sounds { startSound?.play() }
    }

    func livePartial() {  // show the words while the key is still held
        guard !partialBusy, Date().timeIntervalSince(partialAt) > 0.6 else { return }
        partialBusy = true; partialAt = Date()
        var r = URLRequest(url: URL(string: api + "/partial")!)
        r.httpMethod = "POST"
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["wav": wavURL.path])
        let began = started
        URLSession.shared.dataTask(with: r) { data, _, _ in
            DispatchQueue.main.async {
                self.partialBusy = false
                let text = String(data: data ?? Data(), encoding: .utf8) ?? ""
                if self.recorder != nil && self.started == began && !text.isEmpty { self.m.heard = text }
            }
        }.resume()
    }

    func up() {
        guard let r = recorder else { return }
        r.stop(); recorder = nil
        meter?.invalidate()
        if Date().timeIntervalSince(started) < 0.35 { startTyping(); return }  // quick tap: type instead
        m.phase = .thinking
        startSound?.stop(); if prefs.sounds { stopSound?.play() }
        let s = shot
        Task {
            await s?.value  // screenshot is usually done long before release
            post("/hear", ["wav": wavURL.path, "shot": shotPath])
        }
    }

    // In-process capture (ScreenCaptureKit): one permission, no per-press prompts.
    func captureScreen() {
        guard prefs.screenshot, CGPreflightScreenCaptureAccess() else {
            try? FileManager.default.removeItem(atPath: shotPath); shot = nil; return }  // no access: skip, never re-prompt
        let target = NSScreen.screens[screenIndex].deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
            as? CGDirectDisplayID
        let pid = ProcessInfo.processInfo.processIdentifier
        shot = Task.detached {
            try? FileManager.default.removeItem(atPath: shotPath)
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            else { return }
            guard let display = content.displays.first(where: { $0.displayID == target }) ?? content.displays.first
            else { return }
            let mine = content.applications.filter { $0.processID == pid }
            let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
            let cfg = SCStreamConfiguration()
            cfg.width = display.width; cfg.height = display.height  // points, not retina: smaller, faster
            guard let img = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            else { return }
            let rep = NSBitmapImageRep(cgImage: img)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: shotPath))
        }
    }

    // MARK: events from server.py

    func listen() {
        Task {
            while true {
                if let (bytes, _) = try? await URLSession.shared.bytes(from: URL(string: api + "/events")!) {
                    await MainActor.run { self.turn = 0; self.connected = true }
                    do {
                        for try await line in bytes.lines {
                            guard let j = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
                            else { continue }
                            await MainActor.run { self.handle(j) }
                        }
                    } catch {}
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)  // server restarting: retry
            }
        }
    }

    func handle(_ j: [String: Any]) {
        let t = j["turn"] as? Int ?? 0
        if t > turn { turn = t }
        if t != 0 && t < turn { return }
        switch j["phase"] as? String {
        case "heard":
            hideWork?.cancel()
            if m.phase == .idle { place(); spoken = ""; m.text = ""; m.marks = [] }  // proactive briefing
            m.heard = j["text"] as? String ?? ""
            if m.phase != .answer { m.phase = .thinking }
        case "tasks":
            let list = j["tasks"] as? [[String: Any]] ?? []
            m.tasks = list.map { Job(id: $0["id"] as? String ?? "", title: $0["title"] as? String ?? "",
                                     step: $0["step"] as? String ?? "") }
            taskStart = Dictionary(uniqueKeysWithValues: m.tasks.map { ($0.id, taskStart[$0.id] ?? Date()) })
        case "say":
            hideWork?.cancel()
            m.speaking = true
            finishWords()
            words = (j["text"] as? String ?? "").split(separator: " ")
            wordDur = max(0.3, (j["dur"] as? Double ?? 1) - 0.15)
            wordStart = Date()
            let next = words.joined(separator: " ")
            m.full = spoken.isEmpty ? next : spoken + " " + next
            m.phase = .answer
            revealTimer?.invalidate()
            revealTimer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
                self?.reveal()
            }
        case "marks":
            m.marks = (j["marks"] as? [[String: Any]] ?? []).map {
                Mark(x: CGFloat(($0["x"] as? Double) ?? 0), y: CGFloat(($0["y"] as? Double) ?? 0),
                     label: $0["label"] as? String ?? "")
            }
        case "done":
            m.speaking = false
            finishWords()
            hide(after: m.marks.isEmpty ? prefs.linger : max(15, prefs.linger))
        case "settings": showSettings()
        default: break
        }
    }

    func reveal() {
        let i = Int(Date().timeIntervalSince(wordStart) * 30)
        m.level = m.level * 0.4 + CGFloat(i < env.count ? env[i] : 0) * 0.6
        let frac = min(1, Date().timeIntervalSince(wordStart) / wordDur)
        let n = Int((Double(words.count) * frac).rounded(.up))
        let cur = words.prefix(n).joined(separator: " ")
        m.text = spoken.isEmpty ? cur : spoken + " " + cur
        if frac >= 1 && i >= env.count { revealTimer?.invalidate(); m.level = 0; quietSince = Date() }
    }

    func finishWords() {  // commit the current sentence fully
        revealTimer?.invalidate()
        if !words.isEmpty {
            let s = words.joined(separator: " ")
            spoken = spoken.isEmpty ? s : spoken + " " + s
            words = []
            m.text = spoken
        }
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
