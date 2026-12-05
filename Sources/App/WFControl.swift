import SwiftUI
import AppKit
import UserNotifications

struct PairedHeadphones: Identifiable {
    let id: String
    let name: String
}

struct HeadphoneSetting: Identifiable {
    struct Option: Identifiable {
        let id: Int
        let label: String
    }
    let id: String
    let title: String
    let section: String
    let kind: String
    let value: Int?
    let displayValue: String
    let options: [Option]
    let enabled: Bool
    let reason: String
    let privateDetails: String?

    init?(_ row: [String: Any]) {
        guard let id = row["id"] as? String else { return nil }
        self.id = id
        title = row["title"] as? String ?? id
        section = row["section"] as? String ?? "Device"
        kind = row["kind"] as? String ?? "readonly"
        value = row["value"] as? Int
        options = (row["options"] as? [[String: Any]] ?? []).compactMap {
            guard let value = $0["value"] as? Int, let label = $0["label"] as? String else { return nil }
            return Option(id: value, label: label)
        }
        let selectedValue = row["value"] as? Int
        displayValue = row["value"] as? String ?? options.first(where: { $0.id == selectedValue })?.label ?? "Unavailable"
        enabled = row["enabled"] as? Bool ?? false
        reason = row["reason"] as? String ?? ""
        privateDetails = row["privateDetails"] as? String
    }
}

@MainActor
final class HeadphoneModel: ObservableObject {
    let bridge = WFBridge()
    @Published var devices: [PairedHeadphones] = [] { didSet { updateProductImage() } }
    @Published var selectedAddress = "" { didSet { updateProductImage() } }
    @Published var state: [AnyHashable: Any] = [:] { didSet { updateDerived() } }
    @Published var busy = false
    @Published var message = "Connect your paired Sony headphones to get started."
    @Published var failed = false
    @Published var draftBands = [0.0, 0.0, 0.0, 0.0, 0.0]
    @Published var draftBass = 0.0
    @Published var dirty = false
    @Published var touchDraft: [String: Int] = [:]
    @Published var touchMessage = ""
    @Published var touchFailed = false
    @Published var scanning = false
    @Published private(set) var autoReconnect = true
    @Published private(set) var reconnecting = false
    /// True while a user or automatic connection attempt is in flight.
    @Published private(set) var connecting = false
    @Published private(set) var lowBatteryAlerts = true
    private var retryPolicy = ReconnectPolicy()
    private var sleeping = false
    private var stopping = false
    private var workspaceObservers: [NSObjectProtocol] = []
    private var windowObservers: [NSObjectProtocol] = []
    private var lastPoll = Date.distantPast
    private var polling = false
    private(set) var settings: [HeadphoneSetting] = []
    private(set) var touchSettings: [HeadphoneSetting] = []
    private(set) var generalSettings: [HeadphoneSetting] = []
    private(set) var settingSections: [String] = []
    private(set) var productImage: NSImage?
    private var productImageKey = ""
    private var wakeTimer: Timer?
    /// True while the main window or the Menu Bar panel is on screen.
    private var interfaceVisible = true
    private var batteryAlerts = BatteryAlertTracker()
    private var batteryAlertAddress = ""
    var connected: Bool { state["connected"] as? Bool ?? false }
    var mode: String { state["mode"] as? String ?? "" }
    var level: Int { state["ambientLevel"] as? Int ?? 1 }
    var voice: Bool { state["focusOnVoice"] as? Bool ?? false }
    var maxAmbient: Int { max(1, state["maxAmbient"] as? Int ?? 1) }
    var preset: Int { state["preset"] as? Int ?? 0 }
    var presets: [Int] { state["presets"] as? [Int] ?? [] }
    var ambientAvailable: Bool { connected && (state["supportsAmbient"] as? Bool ?? false) }
    var eqAvailable: Bool { connected && (state["supportsEQ"] as? Bool ?? false) }
    var editorAvailable: Bool { eqAvailable && (state["supportsEditor"] as? Bool ?? false) }
    var ambientReason: String { state["ambientReason"] as? String ?? "Waiting for headphone status." }
    var deviceName: String { connected ? state["name"] as? String ?? "Sony headphones" : devices.first(where: { $0.id == selectedAddress })?.name ?? "OpenSound" }
    var isEarbuds: Bool { deviceName.hasPrefix("WF-") || deviceName.contains("LinkBuds") }
    var statusText: String {
        if connected { return "Connected" }
        if connecting { return reconnecting ? "Reconnecting…" : "Connecting…" }
        return "Not connected"
    }
    var batteryReadings: [BatteryReading] {
        guard connected else { return [] }
        if let single = state["batterySingle"] as? Int {
            return [BatteryReading(id: "Battery", level: single, charging: state["singleCharging"] as? Bool ?? false)]
        }
        var readings = [
            BatteryReading(id: "L", level: state["batteryLeft"] as? Int, charging: state["leftCharging"] as? Bool ?? false),
            BatteryReading(id: "R", level: state["batteryRight"] as? Int, charging: state["rightCharging"] as? Bool ?? false)
        ]
        if isEarbuds || state["batteryCase"] is Int {
            readings.append(BatteryReading(id: "Case", level: state["batteryCase"] as? Int, charging: state["caseCharging"] as? Bool ?? false))
        }
        return readings
    }
    var touchDirty: Bool {
        touchSettings.contains { setting in
            guard let draft = touchDraft[setting.id] else { return false }
            return draft != setting.value
        }
    }
    private func updateDerived() {
        settings = (state["settings"] as? [[String: Any]] ?? []).compactMap(HeadphoneSetting.init)
        touchSettings = settings.filter { $0.id.hasPrefix("assignment") }.sorted { $0.id < $1.id }
        generalSettings = settings.filter { !$0.id.hasPrefix("assignment") }
        settingSections = Array(Set(generalSettings.map(\.section))).sorted()
        updateProductImage()
    }
    private func updateProductImage() {
        let reportedModel = settings.first(where: { $0.id == "modelName" })?.displayValue ?? ""
        let key = reportedModel + "|" + deviceName
        guard key != productImageKey else { return }
        productImageKey = key
        productImage = nil
        guard let images = Bundle.main.urls(forResourcesWithExtension: "png", subdirectory: "Devices") else { return }
        let names = [reportedModel, deviceName].map {
            $0.lowercased().replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "_", with: "-")
        }
        let match = images.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).first { url in
            let model = url.deletingPathExtension().lastPathComponent
            return names.contains(where: { $0 == model || $0.contains(model + "-") || $0.hasSuffix("-" + model) })
        }
        productImage = match.flatMap { NSImage(contentsOf: $0) }
    }
    /// Publishes only real changes so unchanged polls do not re-render the UI.
    private func apply(_ snapshot: [AnyHashable: Any]) {
        if !(snapshot as NSDictionary).isEqual(to: state) { state = snapshot }
        checkBattery()
        if !dirty {
            if let bands = snapshot["bands"] as? [Int], bands.count == 5, draftBands != bands.map(Double.init) {
                draftBands = bands.map(Double.init)
            }
            if let bass = snapshot["clearBass"] as? Int, draftBass != Double(bass) { draftBass = Double(bass) }
        }
    }

    init() {
        autoReconnect = UserDefaults.standard.object(forKey: "autoReconnect") as? Bool ?? true
        retryPolicy.enabled = autoReconnect
        let remembered = UserDefaults.standard.string(forKey: "lastHeadphoneAddress") ?? ""
        selectedAddress = remembered
        retryPolicy.remember(remembered, wantsConnection: UserDefaults.standard.bool(forKey: "resumeControlConnection"), now: Date())
        scan()
        let notifications = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(notifications.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.prepareForSleep() }
        })
        workspaceObservers.append(notifications.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sleeping = false; self.retryPolicy.wake(now: Date()); self.scan(); self.scheduleWake()
            }
        })
        lowBatteryAlerts = UserDefaults.standard.object(forKey: "lowBatteryAlerts") as? Bool ?? true
        // Window and Menu Bar panel visibility decide how often to poll.
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification] {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // willClose fires while the window is still visible; check after it closes.
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateInterfaceVisibility() } }
            })
        }
        scheduleWake()
    }
    private func updateInterfaceVisibility() {
        let visible = NSApp.windows.contains { window in
            window.isVisible && window.occlusionState.contains(.visible)
                && !window.className.contains("StatusBar") // the Menu Bar icon itself
        }
        guard visible != interfaceVisible else { return }
        interfaceVisible = visible
        scheduleWake()
    }
    /// Arms a single timer for the next due poll or reconnect attempt. Nothing
    /// is scheduled while idle, busy or polling; their completions call this again.
    private func scheduleWake() {
        wakeTimer?.invalidate(); wakeTimer = nil
        guard !stopping, !sleeping, !busy, !polling,
              let due = WakeSchedule.next(connected: connected, lastPoll: lastPoll,
                                          interfaceVisible: interfaceVisible, reconnectAt: retryPolicy.nextAttempt) else { return }
        let delay = max(0.1, due.timeIntervalSinceNow)
        let timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = min(5, max(0.2, delay * 0.1))
        wakeTimer = timer
    }
    private func tick() {
        defer { scheduleWake() }
        guard !stopping, !sleeping, !busy else { return }
        let now = Date()
        if connected {
            // Draft EQ must not stop connection monitoring in the Menu Bar.
            guard !polling, let due = WakeSchedule.next(connected: true, lastPoll: lastPoll, interfaceVisible: interfaceVisible, reconnectAt: nil),
                  due.timeIntervalSince(now) < 0.5 else { return }
            lastPoll = now
            poll()
        } else if let address = retryPolicy.consumeAttempt(now: now) {
            guard devices.contains(where: { $0.id == address }) else {
                scan(); retryPolicy.disconnected(now: now)
                message = "The previously selected headphones are not paired. Pair them in Bluetooth settings or select another device."
                return
            }
            selectedAddress = address; reconnecting = true; connecting = true
            perform("Reconnecting…") { bridge.connectAddress(address, completion: $0) }
        }
    }
    /// Background status read. It does not set `busy`, so controls stay usable;
    /// user actions queue behind it on the Bluetooth worker.
    private func poll() {
        polling = true
        bridge.pollStatus { [weak self] snapshot, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.polling = false
                defer { self.scheduleWake() }
                guard !self.stopping, !self.sleeping else { return }
                if let snapshot { self.apply(snapshot) }
                if let error { self.message = error; self.failed = true }
                if !self.connected {
                    self.touchDraft.removeAll(); self.touchMessage = ""
                    self.retryPolicy.disconnected(now: Date())
                }
            }
        }
    }
    private func prepareForSleep() {
        sleeping = true; retryPolicy.sleep()
        state = [:]; dirty = false; message = "Mac is sleeping."
        bridge.disconnect { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.state = [:]
                if !self.sleeping { self.retryPolicy.disconnected(now: Date()); self.scheduleWake() }
            }
        }
    }
    func setAutoReconnect(_ enabled: Bool) {
        autoReconnect = enabled
        UserDefaults.standard.set(enabled, forKey: "autoReconnect")
        retryPolicy.setEnabled(enabled, now: Date())
        scheduleWake()
    }
    func setLowBatteryAlerts(_ enabled: Bool) {
        lowBatteryAlerts = enabled
        UserDefaults.standard.set(enabled, forKey: "lowBatteryAlerts")
        batteryAlerts.reset()
        if enabled { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
        else { checkBattery() }
    }
    /// Feeds the latest battery readings to the alert tracker and posts a
    /// notification when the earbuds, case or headphones fall to 20% or 10%.
    private func checkBattery() {
        guard connected, lowBatteryAlerts else { return }
        if batteryAlertAddress != selectedAddress { batteryAlerts.reset(); batteryAlertAddress = selectedAddress }
        let name = deviceName
        if let single = state["batterySingle"] as? Int {
            if let alert = batteryAlerts.update(part: "Headphones", level: single, charging: state["singleCharging"] as? Bool ?? false) {
                postBatteryAlert(id: "headphones", title: "\(name) battery low", body: "\(alert.level)% remaining. Charge your headphones soon.")
            }
            return
        }
        // Earbuds alert on the lower side that is not charging, so one bud in the case does not hide the other.
        let sides = [("Left", state["batteryLeft"] as? Int, state["leftCharging"] as? Bool ?? false),
                     ("Right", state["batteryRight"] as? Int, state["rightCharging"] as? Bool ?? false)]
        let active = sides.filter { !$0.2 && ($0.1 ?? 0) > 0 }
        let lowest = active.compactMap(\.1).min()
        if batteryAlerts.update(part: "Earbuds", level: lowest, charging: active.isEmpty && sides.contains { $0.2 }) != nil {
            let detail = active.compactMap { side in side.1.map { "\(side.0) \($0)%" } }.joined(separator: ", ")
            postBatteryAlert(id: "earbuds", title: "\(name) battery low", body: "\(detail). Charge your earbuds soon.")
        }
        if let alert = batteryAlerts.update(part: "Case", level: state["batteryCase"] as? Int, charging: state["caseCharging"] as? Bool ?? false) {
            postBatteryAlert(id: "case", title: "Charging case battery low", body: "Case \(alert.level)%. Charge the case soon.")
        }
    }
    private func postBatteryAlert(id: String, title: String, body: String) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title; content.body = body; content.sound = .default
            // A fixed identifier per part replaces the previous alert instead of stacking.
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "low-battery-" + id, content: content, trigger: nil))
        }
    }
    func scan() {
        guard !scanning else { return }
        scanning = true
        bridge.listDevices { [weak self] devices in
            MainActor.assumeIsolated {
            guard let self else { return }
            self.scanning = false
            self.devices = devices.compactMap {
                guard let address = $0["address"] as? String else { return nil }
                return PairedHeadphones(id: address, name: $0["name"] as? String ?? "Sony headphones")
            }
            if self.selectedAddress.isEmpty {
                self.selectedAddress = self.devices.first?.id ?? ""
            }
            if self.devices.isEmpty {
                self.message = "Pair your Sony headphones in System Settings → Bluetooth, then refresh devices."
            }
            }
        }
    }
    func perform(_ text: String, announce: Bool = true, action: (@escaping @Sendable ([AnyHashable: Any]?, String?) -> Void) -> Void) {
        guard !busy else { return }
        busy = true
        if announce { message = text; failed = false }
        action { [weak self] snapshot, error in
            MainActor.assumeIsolated {
            guard let self else { return }
            guard !self.stopping else { return }
            self.busy = false; self.reconnecting = false; self.connecting = false
            defer { self.scheduleWake() }
            if snapshot != nil { self.lastPoll = Date() }
            if let snapshot { self.apply(snapshot) }
            if let error { self.message = error; self.failed = true }
            else if announce { self.message = self.connected ? "Updated on your headphones." : "Disconnected."; self.failed = false }
            if !self.connected { self.touchDraft.removeAll(); self.touchMessage = "" }
            if self.sleeping { self.state = [:]; self.retryPolicy.sleep(); return }
            if self.connected {
                self.retryPolicy.succeeded(self.selectedAddress)
                UserDefaults.standard.set(self.selectedAddress, forKey: "lastHeadphoneAddress")
                UserDefaults.standard.set(true, forKey: "resumeControlConnection")
            } else { self.retryPolicy.disconnected(now: Date()) }
            }
        }
    }
    func connect() {
        guard !busy, !sleeping, !selectedAddress.isEmpty else { scan(); return }
        retryPolicy.remember(selectedAddress, wantsConnection: true, now: Date())
        dirty = false; connecting = true
        perform("Connecting…") { bridge.connectAddress(selectedAddress, completion: $0) }
    }
    func connect(to address: String) {
        guard !busy else { return }
        selectedAddress = address; connect()
    }
    func disconnect() {
        guard !busy else { return }
        retryPolicy.userDisconnected()
        UserDefaults.standard.set(false, forKey: "resumeControlConnection")
        dirty = false; perform("Disconnecting…") { bridge.disconnect($0) }
    }
    func refresh() { perform("Refreshing…") { bridge.refresh($0) } }
    func setMode(_ mode: String, level: Int? = nil, voice: Bool? = nil) {
        perform("Applying sound mode…") { bridge.setMode(mode, level: level ?? self.level, voice: voice ?? self.voice, completion: $0) }
    }
    func setPreset(_ preset: Int) {
        dirty = false
        perform("Applying equalizer…") { bridge.setPreset(preset, completion: $0) }
    }
    func setSetting(_ setting: HeadphoneSetting, value: Int) {
        perform("Applying \(setting.title.lowercased())…") { bridge.setSetting(setting.id, value: NSNumber(value: value), completion: $0) }
    }
    func applyTouchControls() {
        let requested = touchDraft.mapValues { NSNumber(value: $0) }
        touchMessage = "Applying touch controls…"; touchFailed = false
        perform("Applying button and touch controls…") { completion in
            bridge.setTouchAssignments(requested) { [weak self] snapshot, error in
                MainActor.assumeIsolated {
                    if error == nil { self?.touchDraft.removeAll() }
                    self?.touchMessage = error ?? "Touch controls confirmed on your headphones."
                    self?.touchFailed = error != nil
                }
                completion(snapshot, error)
            }
        }
    }
    func applyEQ() {
        let bass = Int(draftBass.rounded())
        let bands = draftBands.map { NSNumber(value: Int($0.rounded())) }
        dirty = false
        perform("Applying manual EQ…") { bridge.setCustomBass(bass, bands: bands, completion: $0) }
    }
    func discardDraft() {
        dirty = false
        if let bands = state["bands"] as? [Int], bands.count == 5 { draftBands = bands.map(Double.init) }
        if let bass = state["clearBass"] as? Int { draftBass = Double(bass) }
    }
    func shutdown() {
        stopping = true; retryPolicy.sleep(); wakeTimer?.invalidate()
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
        windowObservers.removeAll()
        workspaceObservers.removeAll(); bridge.shutdown()
    }
}

struct BatteryReading: Identifiable {
    let id: String
    let level: Int?
    let charging: Bool
}

private let accent = Color.accentColor
private let panelTint = Color.accentColor
private let presetNames = [0:"Off", 0x10:"Bright", 0x11:"Excited", 0x12:"Mellow", 0x13:"Relaxed",
                           0x14:"Vocal", 0x15:"Treble Boost", 0x16:"Bass Boost", 0x17:"Speech",
                           0xa0:"Manual", 0xa1:"Custom 1", 0xa2:"Custom 2"]
private struct SoundMode: Identifiable {
    let id: String, title: String, shortTitle: String, icon: String
}
private let soundModes = [SoundMode(id: "anc", title: "Noise Cancelling", shortTitle: "Cancelling", icon: "waveform.slash"),
                          SoundMode(id: "ambient", title: "Ambient Sound", shortTitle: "Ambient", icon: "waveform"),
                          SoundMode(id: "off", title: "Off", shortTitle: "Off", icon: "speaker.slash")]

private func openBluetoothSettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") { NSWorkspace.shared.open(url) }
}

struct BatteryBadge: View {
    let reading: BatteryReading
    var tint: Color = accent
    var body: some View {
        HStack(spacing: 4) {
            Text(reading.id).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(color)
            Text(reading.level.map { "\($0)%" } ?? "–").font(.system(size: 11, weight: .medium)).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(reading.id) battery \(reading.level.map { "\($0) percent" } ?? "unavailable")\(reading.charging ? ", charging" : "")")
    }
    private var symbol: String {
        if reading.charging { return "battery.100percent.bolt" }
        guard let level = reading.level else { return "battery.0percent" }
        if level < 13 { return "battery.0percent" }
        if level < 38 { return "battery.25percent" }
        if level < 63 { return "battery.50percent" }
        if level < 88 { return "battery.75percent" }
        return "battery.100percent"
    }
    private var color: Color {
        guard let level = reading.level else { return .secondary }
        return level <= 20 && !reading.charging ? .orange : tint
    }
}

struct StatusDot: View {
    @ObservedObject var model: HeadphoneModel
    var body: some View {
        HStack(spacing: 5) {
            if model.connecting {
                ProgressView().controlSize(.mini).scaleEffect(0.7).frame(width: 10, height: 10)
            } else {
                Circle().fill(model.connected ? Color.green : Color.gray).frame(width: 6, height: 6)
            }
            Text(model.statusText).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

/// Flat grouped section, styled like the grouped boxes in System Settings.
struct SectionCard<Content: View>: View {
    let title: String?
    let content: Content
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title).font(.system(size: 13, weight: .semibold)).padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quinary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.5))
        }
    }
}

struct PhoneView: View {
    @ObservedObject var model: HeadphoneModel
    @State private var selectedTab = "Sound"
    @State private var draftAmbient = 1.0
    private let bandNames = ["400 Hz", "1 kHz", "2.5 kHz", "6.3 kHz", "16 kHz"]
    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 18) {
                    hero
                    if model.connected {
                        Picker("Section", selection: $selectedTab) {
                            Text("Sound").tag("Sound")
                            Text("Settings").tag("Settings")
                        }.pickerStyle(.segmented).labelsHidden()
                        if selectedTab == "Settings" { settingsTab } else { soundTab }
                        if model.busy || model.failed { activityLine }
                    } else {
                        connectSection
                        SectionCard {
                            Toggle("Automatically reconnect", isOn: Binding(get: { model.autoReconnect }, set: { model.setAutoReconnect($0) }))
                                .toggleStyle(.switch)
                            hint("Reconnects to the last headphones you used when they come back in range or after the Mac wakes.")
                        }
                    }
                }.padding(.horizontal, 16).padding(.bottom, 18)
            }.scrollIndicators(.hidden)
        }
        .font(.system(size: 13))
        .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
        .onAppear { draftAmbient = Double(model.level) }
        .onChange(of: model.level) { draftAmbient = Double(model.level) }
    }

    // MARK: Header and hero

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.deviceName).font(.system(size: 20, weight: .semibold)).lineLimit(1)
                StatusDot(model: model)
            }
            Spacer()
            Menu {
                if model.connected {
                    Button("Refresh Status") { model.refresh() }.disabled(model.busy)
                } else {
                    Button("Refresh Devices") { model.scan() }.disabled(model.scanning)
                }
                Button("Bluetooth Settings…") { openBluetoothSettings() }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 17))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("More")
        }.padding(.horizontal, 18).padding(.top, 4).padding(.bottom, 10)
    }

    private var hero: some View {
        HStack(spacing: 16) {
            Group {
                if let image = model.productImage {
                    Image(nsImage: image).resizable().scaledToFit()
                        .accessibilityLabel("\(model.deviceName) product image")
                } else {
                    Image(systemName: model.isEarbuds ? "earbuds" : "headphones")
                        .font(.system(size: 60, weight: .light)).foregroundStyle(.secondary)
                }
            }
            .frame(width: model.connected ? 150 : 200, height: 92)
            .opacity(model.connected ? 1 : 0.5)
            if model.connected && !model.batteryReadings.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.batteryReadings) { batteryRow($0) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.frame(maxWidth: .infinity)
    }

    private func batteryRow(_ reading: BatteryReading) -> some View {
        let name: String
        switch reading.id { case "L": name = "Left"; case "R": name = "Right"; default: name = reading.id }
        let low = (reading.level ?? 100) <= 20 && !reading.charging
        return HStack(spacing: 6) {
            Image(systemName: batterySymbol(reading)).foregroundStyle(low ? Color.orange : Color.primary)
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(reading.level.map { "\($0)%" } ?? "–").monospacedDigit()
        }
        .font(.system(size: 13))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) battery \(reading.level.map { "\($0) percent" } ?? "unavailable")\(reading.charging ? ", charging" : "")")
    }

    private func batterySymbol(_ reading: BatteryReading) -> String {
        if reading.charging { return "battery.100percent.bolt" }
        guard let level = reading.level else { return "battery.0percent" }
        if level < 13 { return "battery.0percent" }
        if level < 38 { return "battery.25percent" }
        if level < 63 { return "battery.50percent" }
        if level < 88 { return "battery.75percent" }
        return "battery.100percent"
    }

    // MARK: Connection

    @ViewBuilder
    private var connectSection: some View {
        if model.devices.isEmpty && (model.scanning || model.connecting) {
            SectionCard {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(model.connecting ? "Connecting…" : "Looking for paired headphones…").foregroundStyle(.secondary)
                }
            }
        } else if model.devices.isEmpty {
            SectionCard {
                Text("No paired Sony headphones").font(.system(size: 13, weight: .semibold))
                hint("Pair your headphones in System Settings → Bluetooth, then refresh.")
                HStack {
                    Button("Bluetooth Settings…") { openBluetoothSettings() }
                    Spacer()
                    Button("Refresh") { model.scan() }.disabled(model.scanning)
                }
            }
        } else {
            SectionCard {
                if model.devices.count > 1 {
                    Picker("Device", selection: $model.selectedAddress) {
                        ForEach(model.devices) { Text($0.name).tag($0.id) }
                    }.disabled(model.busy)
                }
                Button { model.connect() } label: {
                    HStack(spacing: 6) {
                        if model.connecting { ProgressView().controlSize(.small) }
                        Text(model.connecting ? "Connecting…" : "Connect")
                    }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(model.busy || model.selectedAddress.isEmpty)
                if model.failed {
                    Label { Text(model.message) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                } else if !model.connecting {
                    hint("Take the earbuds out of the case, or turn the headphones on, before connecting.")
                }
            }
        }
    }

    private var activityLine: some View {
        HStack(alignment: .top, spacing: 8) {
            if model.busy { ProgressView().controlSize(.small) }
            else { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            Text(model.message).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
    }

    // MARK: Sound

    private var soundTab: some View {
        VStack(spacing: 18) {
            SectionCard("Ambient Sound Control") {
                if model.ambientAvailable {
                    HStack(spacing: 8) {
                        ForEach(soundModes) { mode in modeButton(mode) }
                    }
                    if model.mode == "ambient" {
                        Divider()
                        sliderRow("Level", value: $draftAmbient, range: 1...Double(max(2, model.maxAmbient)), format: { "\(Int($0))" },
                                  onCommit: { model.setMode("ambient", level: Int(draftAmbient.rounded())) })
                        Toggle("Focus on Voice", isOn: Binding(get: { model.voice }, set: { model.setMode("ambient", voice: $0) }))
                            .toggleStyle(.switch).disabled(model.busy)
                    }
                } else {
                    hint(model.ambientReason)
                }
            }
            SectionCard("Equalizer") {
                if model.presets.isEmpty {
                    hint("This model does not report equalizer presets.")
                } else {
                    Picker("Preset", selection: Binding(get: { model.preset }, set: { model.setPreset($0) })) {
                        ForEach(model.presets, id: \.self) { preset in Text(presetNames[preset] ?? "Preset \(preset)").tag(preset) }
                    }.disabled(!model.eqAvailable || model.busy)
                }
                if model.editorAvailable {
                    Divider()
                    ForEach(0..<5, id: \.self) { i in
                        sliderRow(bandNames[i], value: Binding(get: { model.draftBands[i] }, set: { model.draftBands[i] = $0; model.dirty = true }),
                                  range: -10...10, format: { String(format: "%+.0f", $0) })
                    }
                    Divider()
                    sliderRow("Clear Bass", value: Binding(get: { model.draftBass }, set: { model.draftBass = $0; model.dirty = true }),
                              range: -10...10, format: { String(format: "%+.0f", $0) })
                    if model.dirty {
                        HStack {
                            Button("Cancel") { model.discardDraft() }
                            Spacer()
                            Button("Apply EQ") { model.applyEQ() }.buttonStyle(.borderedProminent)
                        }.disabled(model.busy)
                    }
                }
            }
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, format: @escaping (Double) -> String,
                           onCommit: (() -> Void)? = nil) -> some View {
        HStack(spacing: 10) {
            Text(title).frame(width: 72, alignment: .leading)
            Slider(value: value, in: range, step: 1, onEditingChanged: { editing in if !editing { onCommit?() } })
                .controlSize(.small)
            Text(format(value.wrappedValue)).foregroundStyle(.secondary).monospacedDigit().frame(width: 28, alignment: .trailing)
        }
        .font(.system(size: 12))
        .disabled(model.busy)
        .accessibilityElement(children: .combine)
    }

    private func modeButton(_ mode: SoundMode) -> some View {
        let selected = model.mode == mode.id
        return Button { model.setMode(mode.id) } label: {
            VStack(spacing: 6) {
                Image(systemName: mode.icon).font(.system(size: 18)).frame(height: 22)
                Text(mode.title).font(.system(size: 12)).multilineTextAlignment(.center).lineLimit(2).frame(height: 30)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title).accessibilityValue(selected ? "Selected" : "Not selected")
        .disabled(model.busy)
    }

    // MARK: Settings

    private var settingsTab: some View {
        VStack(spacing: 18) {
            SectionCard("Connection") {
                infoRow("Device", model.deviceName)
                infoRow("Connection", "Bluetooth")
                Divider()
                Toggle("Automatically reconnect", isOn: Binding(get: { model.autoReconnect }, set: { model.setAutoReconnect($0) }))
                    .toggleStyle(.switch)
                hint("Reconnects to the last headphones you used when they come back in range or after the Mac wakes.")
                Toggle("Low battery alerts", isOn: Binding(get: { model.lowBatteryAlerts }, set: { model.setLowBatteryAlerts($0) }))
                    .toggleStyle(.switch)
                hint(model.isEarbuds ? "Notifies you when the earbuds or the charging case fall to 20% and 10%." : "Notifies you when the battery falls to 20% and 10%.")
                Divider()
                HStack {
                    Button("Refresh Status") { model.refresh() }
                    Spacer()
                    Button("Disconnect") { model.disconnect() }
                }.disabled(model.busy)
            }
            if !model.touchSettings.isEmpty {
                SectionCard("Button and Touch Controls") {
                    ForEach(model.touchSettings) { setting in
                        if let value = setting.value {
                            Picker(setting.title, selection: Binding(get: { model.touchDraft[setting.id] ?? value }, set: { model.touchDraft[setting.id] = $0; model.touchMessage = "" })) {
                                ForEach(setting.options) { option in Text(option.label).tag(option.id) }
                            }.disabled(model.busy || !setting.enabled)
                            if let pending = model.touchDraft[setting.id], pending != value {
                                hint("Current: \(setting.displayValue)")
                            }
                            if !setting.enabled { hint(setting.reason) }
                        } else {
                            infoRow(setting.title, "Unavailable")
                            hint(setting.reason)
                        }
                    }
                    hint("Choose both sides, then apply together. Some headphones reject combinations without Playback control.")
                    HStack {
                        Button("Cancel") { model.touchDraft.removeAll(); model.touchMessage = "" }.disabled(!model.touchDirty || model.busy)
                        Spacer()
                        Button("Apply") { model.applyTouchControls() }
                            .buttonStyle(.borderedProminent)
                            .disabled(!model.touchDirty || model.busy)
                    }
                    if !model.touchMessage.isEmpty {
                        Text(model.touchMessage).font(.system(size: 12)).foregroundStyle(model.touchFailed ? Color.orange : Color.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            ForEach(model.settingSections, id: \.self) { section in
                SectionCard(section) {
                    ForEach(model.generalSettings.filter { $0.section == section }) { setting in
                        settingRow(setting)
                    }
                }
            }
            if model.settings.isEmpty {
                hint("No additional controls are available for this protocol profile.")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
            }
        }
    }

    // MARK: Pieces

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }.frame(maxWidth: .infinity)
    }
    @ViewBuilder
    private func settingRow(_ setting: HeadphoneSetting) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if setting.kind == "choice" && setting.enabled && !setting.options.isEmpty, let value = setting.value {
                Picker(setting.title, selection: Binding(get: { value }, set: { model.setSetting(setting, value: $0) })) {
                    ForEach(setting.options) { option in Text(option.label).tag(option.id) }
                }.disabled(model.busy)
            } else {
                infoRow(setting.title, setting.displayValue)
                if let details = setting.privateDetails {
                    DisclosureGroup("Show device names") {
                        Text(details).font(.system(size: 12)).textSelection(.enabled)
                    }.font(.system(size: 12))
                }
                if setting.kind != "readonly" || setting.displayValue == "Unavailable" {
                    hint(setting.reason)
                }
            }
        }
    }
}

/// Compact Menu Bar panel. A window-style extra gives live progress, errors
/// and one-click controls instead of a static menu that closes on every click.
struct MenuBarPanel: View {
    @ObservedObject var model: HeadphoneModel
    @Environment(\.openWindow) private var openWindow
    @State private var draftAmbient = 1.0
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if model.connected { controls } else { connectList }
            Divider()
            Toggle("Automatically reconnect", isOn: Binding(get: { model.autoReconnect }, set: { model.setAutoReconnect($0) }))
                .toggleStyle(.switch).controlSize(.mini).font(.system(size: 12))
            HStack(spacing: 8) {
                Button {
                    openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true)
                } label: { Label("Open OpenSound", systemImage: "macwindow") }
                Spacer()
                if model.connected {
                    Button("Disconnect") { model.disconnect() }.disabled(model.busy)
                }
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .help("Quit OpenSound").accessibilityLabel("Quit OpenSound")
            }.font(.system(size: 12)).controlSize(.small)
        }
        .padding(14).frame(width: 300)
        .onAppear { draftAmbient = Double(model.level); if !model.connected && !model.busy { model.scan() } }
        .onChange(of: model.level) { draftAmbient = Double(model.level) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Group {
                if let image = model.productImage {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    Image(systemName: model.isEarbuds ? "earbuds" : "headphones").font(.system(size: 24)).foregroundStyle(panelTint)
                }
            }.frame(width: 44, height: 44).opacity(model.connected ? 1 : 0.6)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.deviceName).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                StatusDot(model: model)
            }
            Spacer()
            if model.connected {
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).disabled(model.busy).help("Refresh status")
            }
        }
    }

    @ViewBuilder
    private var controls: some View {
        if !model.batteryReadings.isEmpty {
            HStack(spacing: 14) { ForEach(model.batteryReadings) { BatteryBadge(reading: $0, tint: panelTint) } }
        }
        if model.ambientAvailable {
            sectionTitle("Noise control")
            HStack(spacing: 6) {
                ForEach(soundModes) { mode in
                    let selected = model.mode == mode.id
                    Button { model.setMode(mode.id) } label: {
                        VStack(spacing: 4) {
                            Image(systemName: mode.icon).font(.system(size: 15))
                            Text(mode.shortTitle).font(.system(size: 10, weight: .medium))
                        }.frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background(selected ? panelTint : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .contentShape(RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain).disabled(model.busy)
                    .accessibilityLabel(mode.title).accessibilityValue(selected ? "Selected" : "Not selected")
                }
            }
            if model.mode == "ambient" {
                HStack(spacing: 8) {
                    Image(systemName: "ear").foregroundStyle(.secondary)
                    Slider(value: $draftAmbient, in: 1...Double(max(2, model.maxAmbient)), step: 1, onEditingChanged: { editing in
                        if !editing { model.setMode("ambient", level: Int(draftAmbient.rounded())) }
                    }).controlSize(.small).tint(panelTint)
                    Text("\(Int(draftAmbient.rounded()))").font(.system(size: 11)).monospacedDigit().frame(width: 18)
                }.disabled(model.busy)
                Toggle("Focus on Voice", isOn: Binding(get: { model.voice }, set: { model.setMode("ambient", voice: $0) }))
                    .toggleStyle(.switch).controlSize(.mini).font(.system(size: 12)).disabled(model.busy)
            }
        }
        if model.eqAvailable && !model.presets.isEmpty {
            sectionTitle("Equalizer")
            Picker("Equalizer", selection: Binding(get: { model.preset }, set: { model.setPreset($0) })) {
                ForEach(model.presets, id: \.self) { preset in Text(presetNames[preset] ?? "Preset \(preset)").tag(preset) }
            }.labelsHidden().controlSize(.small).disabled(model.busy)
        }
        if model.busy || model.failed { activityLine }
    }

    @ViewBuilder
    private var connectList: some View {
        if model.devices.isEmpty && (model.scanning || model.connecting) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(model.connecting ? "Connecting…" : "Looking for paired headphones…").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        } else if model.devices.isEmpty {
            Text("No paired Sony headphones found.").font(.system(size: 12)).foregroundStyle(.secondary)
            HStack {
                Button("Bluetooth Settings…") { openBluetoothSettings() }
                Spacer()
                Button("Refresh") { model.scan() }.disabled(model.scanning)
            }.font(.system(size: 12)).controlSize(.small)
        } else {
            VStack(spacing: 6) {
                ForEach(model.devices) { device in
                    let active = model.connecting && model.selectedAddress == device.id
                    HStack {
                        Image(systemName: device.name.hasPrefix("WF-") || device.name.contains("LinkBuds") ? "earbuds" : "headphones")
                            .foregroundStyle(.secondary).frame(width: 18)
                        Text(device.name).font(.system(size: 12)).lineLimit(1)
                        Spacer()
                        Button { model.connect(to: device.id) } label: {
                            HStack(spacing: 4) {
                                if active { ProgressView().controlSize(.mini) }
                                Text(active ? "Connecting" : "Connect")
                            }
                        }.controlSize(.small).buttonStyle(.borderedProminent).tint(panelTint).disabled(model.busy)
                    }.padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            if model.failed {
                activityLine
            } else if !model.connecting {
                Text("Take the earbuds out of the case, or turn the headphones on, first.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var activityLine: some View {
        HStack(alignment: .top, spacing: 6) {
            if model.busy { ProgressView().controlSize(.mini) }
            else { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            Text(model.message).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 2)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var model: HeadphoneModel?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        UNUserNotificationCenter.current().delegate = self
        DispatchQueue.main.async {
            guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" || $0.title == "OpenSound" }) else { return }
            window.contentAspectRatio = NSSize(width: 390, height: 780)
            window.contentMinSize = NSSize(width: 360, height: 720)
            window.contentMaxSize = NSSize(width: 480, height: 960)
            window.setContentSize(NSSize(width: 390, height: 780))
            window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { NSApp.windows.first(where: { $0.identifier?.rawValue == "main" || $0.title == "OpenSound" })?.makeKeyAndOrderFront(nil) }
        return true
    }
    func applicationWillTerminate(_ notification: Notification) { model?.shutdown() }
    /// Show low-battery banners even while OpenSound is the active app.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

@main
struct OpenSoundApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = HeadphoneModel()
    var body: some Scene {
        Window("OpenSound", id: "main") {
            PhoneView(model: model).onAppear { delegate.model = model }
                .frame(minWidth: 360, minHeight: 720)
        }.defaultSize(width: 390, height: 780)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandMenu("Controls") { QuickControls(model: model) }
        }
        MenuBarExtra {
            MenuBarPanel(model: model).onAppear { delegate.model = model }
        } label: {
            Image(systemName: model.connected ? "headphones.circle.fill" : "headphones")
                .accessibilityLabel(model.connected ? "OpenSound, connected" : "OpenSound, not connected")
        }.menuBarExtraStyle(.window)
    }
}

struct QuickControls: View {
    @ObservedObject var model: HeadphoneModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Text(model.deviceName)
        Text(model.statusText)
        if model.connected {
            if !model.batteryReadings.isEmpty {
                Text(model.batteryReadings.map { "\($0.id): \($0.level.map { "\($0)%" } ?? "–")" }.joined(separator: "   "))
            }
            Divider()
            Menu("Ambient Sound Control") {
                ForEach(soundModes) { mode in
                    Toggle(mode.title, isOn: Binding(get: { model.mode == mode.id }, set: { if $0 { model.setMode(mode.id) } }))
                }
            }.disabled(!model.ambientAvailable || model.busy)
            Menu("Equalizer") {
                ForEach(model.presets, id: \.self) { preset in
                    Toggle(presetNames[preset] ?? "Preset \(preset)", isOn: Binding(get: { model.preset == preset }, set: { if $0 { model.setPreset(preset) } }))
                }
            }.disabled(!model.eqAvailable || model.busy)
            Button("Refresh Status") { model.refresh() }.disabled(model.busy)
            Button("Disconnect") { model.disconnect() }.disabled(model.busy)
        } else {
            ForEach(model.devices) { device in
                Button("Connect \(device.name)") { model.connect(to: device.id) }.disabled(model.busy)
            }
            Button("Refresh Devices") { model.scan() }.disabled(model.scanning || model.busy)
        }
        if model.failed { Text(model.message) }
        Divider()
        Toggle("Automatically Reconnect", isOn: Binding(get: { model.autoReconnect }, set: { model.setAutoReconnect($0) }))
        Button("Show OpenSound") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }.keyboardShortcut("o")
    }
}
