import AppKit
import SwiftUI
import Combine
import CoreAudio
import AudioToolbox

// Reversible test build only. This overlay is NOT an operating-system security lock.
@MainActor final class MacGuardModel: ObservableObject {
    @Published var status = "Monitoring 23:00–07:00"
    @Published var locked = false
    @Published var secondsToWake: Int = 0
    @Published var showRequest = false
    @Published var showEmergency = false
    @Published var requestReason = ""
    @Published var emergencyReason = ""
    @Published var challengeAnswer = ""
    @Published var challenge = ""
    @Published var emergencyDelay = 10
    @Published var requestRecorded = false

    let warningMinutes = [15, 10, 5, 3, 1]
    let overlays = OverlayManager()
    private var scheduledDeadline: Date?
    private var extensionExpires: Date?
    private var lastWarningKey = ""
    private var savedVolume: Float?
    private var savedAudioDevice: AudioDeviceID?
    private var volumeChanged = false
    private var timer: Timer?
    private let logURL: URL

    init() {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacGuard", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        logURL = directory.appendingPathComponent("events.log")
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tick()
    }

    func writeEvent(_ message: String) {
        let record = "\(ISO8601DateFormatter().string(from: Date())) \(message.replacingOccurrences(of: "\n", with: " "))\n"
        guard let data = record.data(using: .utf8) else { return }
        if !FileManager.default.fileExists(atPath: logURL.path) {
            _ = FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        if let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        }
    }

    func tick() {
        let now = Date()
        if let until = extensionExpires, now < until {
            status = "Extended until \(until.formatted(date: .omitted, time: .shortened))"
            return
        }
        if extensionExpires != nil {
            extensionExpires = nil
            writeEvent("Temporary extension ended")
        }
        let cal = Calendar.current
        let currentMinute = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        let remaining: TimeInterval
        let shouldLock: Bool
        if let test = scheduledDeadline {
            remaining = test.timeIntervalSince(now)
            shouldLock = remaining <= 0
        } else {
            let bedtime = 23 * 60
            shouldLock = currentMinute >= bedtime || currentMinute < 7 * 60
            let nextBedtime = cal.nextDate(after: now, matching: DateComponents(hour: 23, minute: 0), matchingPolicy: .nextTime)!
            remaining = nextBedtime.timeIntervalSince(now)
        }
        if shouldLock {
            lock()
        } else {
            if locked { unlock(note: "Scheduled unlock") }
            let minuteMark = Int(ceil(remaining / 60))
            if warningMinutes.contains(minuteMark) && remaining > 0 {
                let key = "\(minuteMark)-\(Int(now.timeIntervalSince1970 / 60))"
                if key != lastWarningKey {
                    lastWarningKey = key
                    status = "\(minuteMark) minutes until downtime"
                    writeEvent("Warning: \(minuteMark) minutes")
                    let notification = NSUserNotification()
                    notification.title = "MacGuard bedtime warning"
                    notification.informativeText = status
                    NSUserNotificationCenter.default.deliver(notification)
                }
            }
        }
        if locked {
            let wake = cal.nextDate(after: now, matching: DateComponents(hour: 7, minute: 0), matchingPolicy: .nextTime)!
            secondsToWake = max(0, Int(wake.timeIntervalSince(now)))
        }
        if showEmergency && emergencyDelay > 0 { emergencyDelay -= 1 }
    }

    func testCountdown() {
        scheduledDeadline = Date().addingTimeInterval(20)
        writeEvent("20-second test started")
        status = "Test countdown running"
    }
    func testLock() {
        scheduledDeadline = Date().addingTimeInterval(-1)
        lock()
    }
    func lock() {
        guard !locked else { return }
        locked = true
        status = "Downtime active"
        requestRecorded = false
        showEmergency = false
        showRequest = false
        muteAudio()
        overlays.show(model: self)
        writeEvent("Downtime activated")
    }
    func unlock(note: String = "Developer unlock") {
        overlays.hide()
        restoreAudio()
        locked = false
        scheduledDeadline = nil
        status = note
        writeEvent(note)
    }
    func extend(minutes: Int) {
        unlock(note: "Local extension for \(minutes) minutes")
        extensionExpires = Date().addingTimeInterval(Double(minutes * 60))
    }
    func requestTime() {
        let reason = requestReason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard reason.count >= 5 else { return }
        writeEvent("Additional time requested: \(reason)")
        requestRecorded = true
        showRequest = false
        // Deliberately does not claim a parent was notified: cloud integration is pending.
    }
    func beginEmergency() {
        challenge = String((0..<6).compactMap { _ in "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".randomElement() })
        challengeAnswer = ""
        emergencyReason = ""
        emergencyDelay = 10
        showRequest = false
        showEmergency = true
    }
    func confirmEmergency() {
        guard emergencyDelay == 0,
              challengeAnswer.uppercased().trimmingCharacters(in: .whitespacesAndNewlines) == challenge,
              emergencyReason.trimmingCharacters(in: .whitespacesAndNewlines).count >= 8 else { return }
        writeEvent("EMERGENCY OVERRIDE: \(emergencyReason)")
        extend(minutes: 15)
    }

    private func muteAudio() {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return }
        var volumeAddress = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMasterVolume,
                                                       mScope: kAudioDevicePropertyScopeOutput,
                                                       mElement: kAudioObjectPropertyElementMain)
        var volume: Float = 0
        size = UInt32(MemoryLayout<Float>.size)
        guard AudioObjectGetPropertyData(device, &volumeAddress, 0, nil, &size, &volume) == noErr else { return }
        savedVolume = volume
        savedAudioDevice = device
        var zero: Float = 0
        volumeChanged = AudioObjectSetPropertyData(device, &volumeAddress, 0, nil, size, &zero) == noErr
    }
    private func restoreAudio() {
        guard volumeChanged, let device = savedAudioDevice, var volume = savedVolume else { return }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMasterVolume,
                                                 mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        _ = AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float>.size), &volume)
        volumeChanged = false
    }
}

@MainActor final class OverlayManager {
    private var windows = [NSWindow]()
    func show(model: MacGuardModel) {
        hide()
        for screen in NSScreen.screens {
            let win = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
            win.level = .screenSaver
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            win.isOpaque = false
            win.backgroundColor = .clear
            win.contentView = NSHostingView(rootView: LockScreen(model: model))
            win.makeKeyAndOrderFront(nil)
            windows.append(win)
        }
        NSApp.activate(ignoringOtherApps: true)
    }
    func hide() {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }
}

struct FrostedBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .fullScreenUI
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct LockScreen: View {
    @ObservedObject var model: MacGuardModel
    var body: some View {
        ZStack {
            FrostedBackground().ignoresSafeArea()
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "moon.stars.fill").font(.system(size: 56)).foregroundStyle(.indigo)
                Text("Time to switch off.").font(.system(size: 38, weight: .semibold))
                Text("Your scheduled screen time has ended.").foregroundStyle(.secondary)
                Text(String(format: "%02d:%02d:%02d", model.secondsToWake / 3600, model.secondsToWake % 3600 / 60, model.secondsToWake % 60))
                    .font(.system(size: 32, design: .monospaced))
                Text("Until scheduled unlock").foregroundStyle(.secondary)
                Button("Request additional time") { model.showRequest = true; model.showEmergency = false }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                Button("Emergency override") { model.beginEmergency() }
                if model.requestRecorded {
                    Text("Request recorded locally; remote approval is not connected yet.")
                        .foregroundStyle(.yellow)
                }
                Text("TEST MODE — Control + Option + Command + U to unlock")
                    .font(.caption).foregroundStyle(.secondary).padding(.top, 22)
            }
            .frame(maxWidth: 570).padding(44)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
            if model.showRequest { requestSheet }
            if model.showEmergency { emergencySheet }
        }
        .preferredColorScheme(.dark)
    }
    private var requestSheet: some View {
        dialog {
            Text("Request additional time").font(.title2).bold()
            TextField("Why do you need more time?", text: $model.requestReason)
            HStack {
                Button("Cancel") { model.showRequest = false }
                Button("Record request") { model.requestTime() }
                    .disabled(model.requestReason.trimmingCharacters(in: .whitespacesAndNewlines).count < 5)
            }
        }
    }
    private var emergencySheet: some View {
        dialog {
            Text("Emergency override").font(.title2).bold()
            Text("This action is logged. Parent notifications are NOT live in V0.1.")
                .foregroundStyle(.yellow)
            TextField("Reason for override (8+ characters)", text: $model.emergencyReason)
            Text("Type: \(model.challenge)").font(.system(.body, design: .monospaced)).bold()
            TextField("Challenge code", text: $model.challengeAnswer)
            Text("Available in \(model.emergencyDelay) seconds")
            HStack {
                Button("Cancel") { model.showEmergency = false }
                Button("Unlock for 15 minutes") { model.confirmEmergency() }
                    .disabled(model.emergencyDelay > 0 ||
                              model.emergencyReason.trimmingCharacters(in: .whitespacesAndNewlines).count < 8 ||
                              model.challengeAnswer.uppercased().trimmingCharacters(in: .whitespacesAndNewlines) != model.challenge)
            }
        }
    }
    private func dialog<Content: View>(@ViewBuilder _ contents: () -> Content) -> some View {
        Color.black.opacity(0.85).ignoresSafeArea()
            .overlay {
                VStack(spacing: 18, content: contents)
                    .padding(28).frame(width: 490)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            }
    }
}

struct AdminWindow: View {
    @ObservedObject var model: MacGuardModel
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Image(systemName: "shield.lefthalf.filled")
                Text("MacGuard").font(.title2).bold()
                Spacer()
                Text("V0.1 TEST").foregroundStyle(.secondary)
            }
            Divider()
            Text(model.status)
            Text("Scheduled downtime: 23:00–07:00")
            Text("Warnings: 15, 10, 5, 3 and 1 minutes before")
                .foregroundStyle(.secondary)
            Divider()
            Button("Simulate: lock in 20 seconds") { model.testCountdown() }
            Button("Test lock now") { model.testLock() }
            Button("Developer unlock") { model.unlock() }
            Button("Grant 15 minutes") { model.extend(minutes: 15) }
            Spacer()
            Text("Emergency escape: Control + Option + Command + U")
                .font(.caption).foregroundStyle(.orange)
            Text("Visual prototype only. Not a secure child-account lock.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(22).frame(width: 435, height: 370)
    }
}

@MainActor final class GuardAppDelegate: NSObject, NSApplicationDelegate {
    var model: MacGuardModel!
    var window: NSWindow!
    var tray: NSStatusItem!
    var localMonitor: Any?
    var globalMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = MacGuardModel()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 435, height: 370),
                          styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "MacGuard — Developer Controls"
        window.contentView = NSHostingView(rootView: AdminWindow(model: model))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        tray = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        tray.button?.title = "🛡"
        let menu = NSMenu()
        let show = NSMenuItem(title: "Show controls", action: #selector(showWindow), keyEquivalent: "")
        show.target = self; menu.addItem(show)
        let escape = NSMenuItem(title: "Developer unlock", action: #selector(escapeLock), keyEquivalent: "u")
        escape.keyEquivalentModifierMask = [.command, .option, .control]
        escape.target = self; menu.addItem(escape)
        let quit = NSMenuItem(title: "Quit", action: #selector(quitGuard), keyEquivalent: "q")
        quit.target = self; menu.addItem(quit)
        tray.menu = menu
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if self?.isEscape(event) == true { self?.model.unlock(); return nil }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard self?.isEscape(event) == true else { return }
            Task { @MainActor in self?.model.unlock() }
        }
    }
    func isEscape(_ event: NSEvent) -> Bool {
        let required: NSEvent.ModifierFlags = [.command, .option, .control]
        return event.charactersIgnoringModifiers?.lowercased() == "u"
            && event.modifierFlags.intersection(required) == required
    }
    @objc func showWindow() { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    @objc func escapeLock() { model.unlock() }
    @objc func quitGuard() { model.unlock(note: "Quit"); NSApp.terminate(nil) }
}
@main struct MacGuardEntry {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = GuardAppDelegate()
        app.delegate = delegate
        app.run()
    }
}
