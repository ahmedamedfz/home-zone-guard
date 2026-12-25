import Cocoa
import Combine
import CoreGraphics
import Foundation
import IOKit
import IOKit.pwr_mgt
import SwiftUI
import SystemConfiguration

// MARK: - Private Framework Bridges

private typealias DisplayServicesGetBrightnessFunc = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
private typealias DisplayServicesSetBrightnessFunc = @convention(c) (CGDirectDisplayID, Float) -> Int32
private typealias SACLockScreenImmediateFunc = @convention(c) () -> Void

final class SystemBridges {
    static let shared = SystemBridges()

    private let displayServicesHandle: UnsafeMutableRawPointer?
    private let loginHandle: UnsafeMutableRawPointer?

    private let getBrightnessFn: DisplayServicesGetBrightnessFunc?
    private let setBrightnessFn: DisplayServicesSetBrightnessFunc?
    private let lockScreenFn: SACLockScreenImmediateFunc?

    private init() {
        displayServicesHandle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        if let h = displayServicesHandle {
            if let sym = dlsym(h, "DisplayServicesGetBrightness") {
                getBrightnessFn = unsafeBitCast(sym, to: DisplayServicesGetBrightnessFunc.self)
            } else {
                getBrightnessFn = nil
            }
            if let sym = dlsym(h, "DisplayServicesSetBrightness") {
                setBrightnessFn = unsafeBitCast(sym, to: DisplayServicesSetBrightnessFunc.self)
            } else {
                setBrightnessFn = nil
            }
        } else {
            getBrightnessFn = nil
            setBrightnessFn = nil
        }

        loginHandle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY)
        if let h = loginHandle, let sym = dlsym(h, "SACLockScreenImmediate") {
            lockScreenFn = unsafeBitCast(sym, to: SACLockScreenImmediateFunc.self)
        } else {
            lockScreenFn = nil
        }
    }

    func getBrightness() -> Float? {
        guard let fn = getBrightnessFn else { return nil }
        var value: Float = 0.5
        let status = fn(CGMainDisplayID(), &value)
        return status == 0 ? value : nil
    }

    @discardableResult
    func setBrightness(_ value: Float) -> Bool {
        guard let fn = setBrightnessFn else { return false }
        let clamped = max(0.0, min(1.0, value))
        return fn(CGMainDisplayID(), clamped) == 0
    }

    func lockScreenImmediate() {
        if let fn = lockScreenFn {
            fn()
        } else {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            task.arguments = ["displaysleepnow"]
            try? task.run()
        }
    }

    func isScreenLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return false
        }
        return (dict["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    func systemIdleSeconds() -> Double {
        var iterator: io_iterator_t = 0
        defer { if iterator != 0 { IOObjectRelease(iterator) } }

        let result = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"), &iterator)
        guard result == KERN_SUCCESS else { return 0 }

        let entry = IOIteratorNext(iterator)
        guard entry != 0 else { return 0 }
        defer { IOObjectRelease(entry) }

        var unmanagedDict: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry, &unmanagedDict, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = unmanagedDict?.takeRetainedValue() as? [String: Any],
              let idleObj = dict["HIDIdleTime"] else {
            return 0
        }

        if let num = idleObj as? NSNumber {
            return num.doubleValue / 1_000_000_000.0
        }
        return 0
    }
}

// MARK: - Config

struct Config: Codable, Equatable {
    var homeRouterMACs: [String]
    var homeGatewayIPs: [String]
    var homeIdleDimSeconds: Double
    var homeDimBrightness: Float
    var homeLockEnabled: Bool
    var homeIdleLockSeconds: Double
    var awayIdleLockSeconds: Double
    var foreignGraceSeconds: Double
    var offlineGraceSeconds: Double
    var networkPollSeconds: Double

    static let defaultConfig = Config(
        homeRouterMACs: [],
        homeGatewayIPs: [],
        homeIdleDimSeconds: 180,
        homeDimBrightness: 0.01,
        homeLockEnabled: false,
        homeIdleLockSeconds: 600,
        awayIdleLockSeconds: 120,
        foreignGraceSeconds: 5,
        offlineGraceSeconds: 180,
        networkPollSeconds: 10
    )

    enum CodingKeys: String, CodingKey {
        case homeRouterMACs, homeGatewayIPs, homeIdleDimSeconds, homeDimBrightness
        case homeLockEnabled, homeIdleLockSeconds
        case awayIdleLockSeconds, foreignGraceSeconds, offlineGraceSeconds
        case networkPollSeconds
    }

    init(
        homeRouterMACs: [String],
        homeGatewayIPs: [String],
        homeIdleDimSeconds: Double,
        homeDimBrightness: Float,
        homeLockEnabled: Bool,
        homeIdleLockSeconds: Double,
        awayIdleLockSeconds: Double,
        foreignGraceSeconds: Double,
        offlineGraceSeconds: Double,
        networkPollSeconds: Double
    ) {
        self.homeRouterMACs = homeRouterMACs
        self.homeGatewayIPs = homeGatewayIPs
        self.homeIdleDimSeconds = homeIdleDimSeconds
        self.homeDimBrightness = homeDimBrightness
        self.homeLockEnabled = homeLockEnabled
        self.homeIdleLockSeconds = homeIdleLockSeconds
        self.awayIdleLockSeconds = awayIdleLockSeconds
        self.foreignGraceSeconds = foreignGraceSeconds
        self.offlineGraceSeconds = offlineGraceSeconds
        self.networkPollSeconds = networkPollSeconds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        homeRouterMACs = try c.decodeIfPresent([String].self, forKey: .homeRouterMACs) ?? Self.defaultConfig.homeRouterMACs
        homeGatewayIPs = try c.decodeIfPresent([String].self, forKey: .homeGatewayIPs) ?? Self.defaultConfig.homeGatewayIPs
        homeIdleDimSeconds = try c.decodeIfPresent(Double.self, forKey: .homeIdleDimSeconds) ?? Self.defaultConfig.homeIdleDimSeconds
        homeDimBrightness = try c.decodeIfPresent(Float.self, forKey: .homeDimBrightness) ?? Self.defaultConfig.homeDimBrightness
        homeLockEnabled = try c.decodeIfPresent(Bool.self, forKey: .homeLockEnabled) ?? Self.defaultConfig.homeLockEnabled
        homeIdleLockSeconds = try c.decodeIfPresent(Double.self, forKey: .homeIdleLockSeconds) ?? Self.defaultConfig.homeIdleLockSeconds
        awayIdleLockSeconds = try c.decodeIfPresent(Double.self, forKey: .awayIdleLockSeconds) ?? Self.defaultConfig.awayIdleLockSeconds
        foreignGraceSeconds = try c.decodeIfPresent(Double.self, forKey: .foreignGraceSeconds) ?? Self.defaultConfig.foreignGraceSeconds
        offlineGraceSeconds = try c.decodeIfPresent(Double.self, forKey: .offlineGraceSeconds) ?? Self.defaultConfig.offlineGraceSeconds
        networkPollSeconds = try c.decodeIfPresent(Double.self, forKey: .networkPollSeconds) ?? Self.defaultConfig.networkPollSeconds
    }

    static var configURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/home-zone-guard/config.json")
    }

    static var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/home-zone-guard.log")
    }

    static func loadOrCreate() -> Config {
        let url = configURL
        if FileManager.default.fileExists(atPath: url.path),
           let data = try? Data(contentsOf: url),
           var cfg = try? JSONDecoder().decode(Config.self, from: data) {
            cfg.homeRouterMACs = cfg.homeRouterMACs.map { normalizeMAC($0) }
            return cfg
        }
        let cfg = defaultConfig
        save(cfg)
        return cfg
    }

    static func save(_ config: Config) {
        let url = configURL
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

// MARK: - Network Detection & IPC

func isValidMAC(_ raw: String) -> Bool {
    let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "-", with: ":")
        .lowercased()
    let parts = cleaned.split(separator: ":")
    guard parts.count == 6 else { return false }
    let hexChars = CharacterSet(charactersIn: "0123456789abcdef")
    return parts.allSatisfy { part in
        part.count >= 1 && part.count <= 2 && part.unicodeScalars.allSatisfy { hexChars.contains($0) }
    }
}

func normalizeMAC(_ raw: String) -> String {
    let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "-", with: ":")
        .lowercased()
        .split(separator: ":")
    guard parts.count == 6 else { return raw.lowercased() }
    return parts.map { $0.count == 1 ? "0\($0)" : String($0) }.joined(separator: ":")
}

enum IPCNotifications {
    static let reloadConfig = Notification.Name("com.ahmadfariz.home-zone-guard.reload")
    static let controlCommand = Notification.Name("com.ahmadfariz.home-zone-guard.command")
}

private func runCommand(_ path: String, _ args: [String], timeout: TimeInterval = 3.0) -> String {
    return autoreleasepool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args

        let pipe = Pipe()
        let readHandle = pipe.fileHandleForReading
        let writeHandle = pipe.fileHandleForWriting
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        defer {
            try? readHandle.close()
            try? writeHandle.close()
        }

        do {
            try process.run()
        } catch {
            log("Warning: failed to run \(path): \(error)")
            return ""
        }

        try? writeHandle.close()

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }

        let data = (try? readHandle.readToEnd()) ?? Data()
        return String(data: data, encoding: .utf8) ?? ""
    }
}

struct NetworkProbe {
    let gatewayIP: String?
    let routerMACs: [String]
    let allLocalMACs: [String]
}

func probeCurrentNetwork(homeGatewayIPs: [String] = [], refreshARP: Bool = false) -> NetworkProbe {
    let routeOut = runCommand("/sbin/route", ["-n", "get", "default"])
    var gateway: String?
    for line in routeOut.split(separator: "\n") {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("gateway:") {
            gateway = trimmed.replacingOccurrences(of: "gateway:", with: "")
                .trimmingCharacters(in: .whitespaces)
            break
        }
    }

    var targetIPs: [String] = []
    if let gw = gateway, !gw.isEmpty {
        targetIPs.append(gw)
    }
    for ip in homeGatewayIPs where !ip.isEmpty && !targetIPs.contains(ip) {
        targetIPs.append(ip)
    }

    if refreshARP {
        for ip in targetIPs {
            _ = runCommand("/sbin/ping", ["-c", "1", "-W", "500", ip], timeout: 1.2)
        }
    }

    let arpOut = runCommand("/usr/sbin/arp", ["-an"])
    var gatewayMACs: Set<String> = []
    var allMACs: Set<String> = []
    let targetSet = Set(targetIPs)

    for line in arpOut.split(separator: "\n") {
        let tokens = line.split(separator: " ")
        guard let atIndex = tokens.firstIndex(of: "at"), atIndex + 1 < tokens.count else { continue }
        let candidate = String(tokens[atIndex + 1])
        guard candidate.contains(":") && candidate != "(incomplete)" else { continue }
        let mac = normalizeMAC(candidate)
        allMACs.insert(mac)

        if tokens.count >= 2 {
            let ipToken = String(tokens[1]).trimmingCharacters(in: CharacterSet(charactersIn: "()"))
            if targetSet.contains(ipToken) {
                gatewayMACs.insert(mac)
            }
        }
    }

    return NetworkProbe(
        gatewayIP: gateway,
        routerMACs: Array(gatewayMACs).sorted(),
        allLocalMACs: Array(allMACs).sorted()
    )
}

// MARK: - Power Assertions

final class AwakeManager {
    private var displayAssertionID: IOPMAssertionID = 0
    private var systemAssertionID: IOPMAssertionID = 0
    private(set) var isActive = false

    func enable() {
        guard !isActive else { return }
        let reason = "Home Zone Guard: keeping MacBook awake in home zone for Antigravity" as CFString
        let r1 = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &displayAssertionID
        )
        let r2 = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &systemAssertionID
        )
        if r1 == kIOReturnSuccess || r2 == kIOReturnSuccess {
            isActive = true
        }
    }

    func disable() {
        guard isActive else { return }
        if displayAssertionID != 0 {
            IOPMAssertionRelease(displayAssertionID)
            displayAssertionID = 0
        }
        if systemAssertionID != 0 {
            IOPMAssertionRelease(systemAssertionID)
            systemAssertionID = 0
        }
        isActive = false
    }

    deinit {
        disable()
    }
}

// MARK: - Logging & Formatting

func log(_ message: String) {
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = TimeZone.current
    let ts = formatter.string(from: Date())
    print("[\(ts)] \(message)")
    fflush(stdout)
}

func formatDuration(_ seconds: Int) -> String {
    if seconds < 60 { return "\(seconds)s" }
    let mins = seconds / 60
    let rem = seconds % 60
    if rem == 0 {
        return mins == 1 ? "1 min" : "\(mins) min"
    }
    return "\(mins)m \(rem)s"
}

// MARK: - Guard Engine

enum Zone: String {
    case unknown
    case home
    case away
}

final class HomeZoneGuardEngine: ObservableObject {
    static let shared = HomeZoneGuardEngine(config: Config.loadOrCreate())

    @Published var config: Config
    @Published private(set) var currentZone: Zone = .unknown
    @Published private(set) var isPaused: Bool = false
    @Published private(set) var isDimmed: Bool = false
    @Published private(set) var idleSeconds: Double = 0
    @Published private(set) var currentBrightness: Float = 0.5
    @Published private(set) var detectedGatewayIP: String = "None"
    @Published private(set) var detectedMACs: [String] = []
    @Published private(set) var graceRemainingSeconds: Int? = nil
    @Published private(set) var statusFeedback: String = ""

    private let awake = AwakeManager()
    private let bridges = SystemBridges.shared
    private let probeQueue = DispatchQueue(label: "com.ahmadfariz.home-zone-guard.probe", qos: .utility)

    private var started = false
    private var homeLostSince: Date?
    private var lastAwayARPRefreshAt: Date?
    private var lastNetworkCheckAt: Date = .distantPast
    private var savedBrightness: Float?
    private var lastIdleSeconds: Double = 0
    private var lastAwayLockAt: Date?
    private var lastHomeLockAt: Date?
    private var manualDimActive: Bool = false
    private var isProbingNetwork: Bool = false

    private var scStore: SCDynamicStore?
    private var idleTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []

    var menuBarSymbol: String {
        if isPaused { return "pause.circle" }
        switch currentZone {
        case .home:
            return isDimmed ? "moon.fill" : "house.fill"
        case .away:
            return "lock.shield.fill"
        case .unknown:
            return "shield"
        }
    }

    var statusSubtitle: String {
        if isPaused { return "Paused" }
        switch currentZone {
        case .home:
            if let rem = graceRemainingSeconds {
                return "Home • Grace \(rem)s"
            }
            return isDimmed ? "Home • Dimmed" : "Home • Awake"
        case .away:
            return "Away • Protected"
        case .unknown:
            return "Detecting…"
        }
    }

    init(config: Config) {
        self.config = config
        if let b = bridges.getBrightness() {
            self.currentBrightness = b
        }
    }

    func startIfNeeded() {
        guard !started else { return }
        started = true
        log("Starting home-zone-guard UI (homeRouterMACs=\(config.homeRouterMACs), dimAfter=\(Int(config.homeIdleDimSeconds))s, dimLevel=\(Int(round(config.homeDimBrightness * 100)))%, awayLockAfter=\(Int(config.awayIdleLockSeconds))s, foreignGrace=\(Int(config.foreignGraceSeconds))s, offlineGrace=\(Int(config.offlineGraceSeconds))s, netPoll=\(Int(config.networkPollSeconds))s)")

        setupSignalHandlers()
        setupWorkspaceObservers()
        setupNetworkObserver()
        setupIPCObservers()

        triggerNetworkCheck(immediate: false)

        idleTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            autoreleasepool {
                self?.onOneSecondTick()
            }
        }
    }

    func updateConfig(_ mutate: (inout Config) -> Void) {
        var next = config
        mutate(&next)
        next.homeDimBrightness = max(0.0, min(0.5, next.homeDimBrightness))
        next.homeIdleDimSeconds = max(10, next.homeIdleDimSeconds)
        next.homeIdleLockSeconds = max(15, next.homeIdleLockSeconds)
        next.awayIdleLockSeconds = max(10, next.awayIdleLockSeconds)
        next.foreignGraceSeconds = max(1, next.foreignGraceSeconds)
        next.offlineGraceSeconds = max(10, next.offlineGraceSeconds)
        next.networkPollSeconds = max(2, next.networkPollSeconds)
        config = next
        Config.save(next)

        if isDimmed {
            if bridges.setBrightness(next.homeDimBrightness) {
                currentBrightness = next.homeDimBrightness
            }
        }
    }

    func setActive(_ active: Bool) {
        let shouldPause = !active
        guard shouldPause != isPaused else { return }
        isPaused = shouldPause
        if isPaused {
            log("Guard PAUSED by user -> releasing awake assertions and restoring brightness")
            awake.disable()
            restoreBrightnessIfDimmed()
            graceRemainingSeconds = nil
            homeLostSince = nil
        } else {
            log("Guard RESUMED by user -> re-evaluating zone")
            currentZone = .unknown
            triggerNetworkCheck(immediate: false)
        }
    }

    func toggleDimNow() {
        if isDimmed {
            manualDimActive = false
            restoreBrightnessIfDimmed()
            return
        }
        if let current = bridges.getBrightness() {
            if current > max(config.homeDimBrightness + 0.02, 0.05) {
                savedBrightness = current
            }
            if bridges.setBrightness(config.homeDimBrightness) {
                isDimmed = true
                manualDimActive = true
                currentBrightness = config.homeDimBrightness
                log("Manual dim -> brightness set to \(Int(round(config.homeDimBrightness * 100)))%")
            }
        }
    }

    func testDimBriefly() {
        guard let original = bridges.getBrightness() else { return }
        let target = config.homeDimBrightness
        _ = bridges.setBrightness(target)
        currentBrightness = target
        showFeedback("Testing \(Int(round(target * 100)))% brightness…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self = self else { return }
            _ = self.bridges.setBrightness(original)
            self.currentBrightness = original
        }
    }

    func lockNow() {
        log("Manual lock triggered from menu bar")
        restoreBrightnessIfDimmed()
        bridges.lockScreenImmediate()
    }

    func addCurrentRouter() {
        probeQueue.async { [weak self] in
            guard let self = self else { return }
            let probe = probeCurrentNetwork(homeGatewayIPs: self.config.homeGatewayIPs, refreshARP: true)
            DispatchQueue.main.async {
                guard !probe.routerMACs.isEmpty else {
                    self.showFeedback("No router detected on current network")
                    return
                }
                var added: [String] = []
                self.updateConfig { cfg in
                    for mac in probe.routerMACs where !cfg.homeRouterMACs.contains(mac) {
                        cfg.homeRouterMACs.append(mac)
                        added.append(mac)
                    }
                    if let gw = probe.gatewayIP, !gw.isEmpty, !cfg.homeGatewayIPs.contains(gw) {
                        cfg.homeGatewayIPs.append(gw)
                    }
                }
                if added.isEmpty {
                    self.showFeedback("Current router is already registered")
                } else {
                    log("Added home router MAC(s): \(added)")
                    self.showFeedback("Added \(added.joined(separator: ", "))")
                    self.triggerNetworkCheck(immediate: false)
                }
            }
        }
    }

    @discardableResult
    func addCustomRouterMAC(_ rawMAC: String, gatewayIP: String? = nil) -> Bool {
        let trimmed = rawMAC.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidMAC(trimmed) else {
            showFeedback("Invalid MAC address (use aa:bb:cc:dd:ee:ff)")
            return false
        }
        let mac = normalizeMAC(trimmed)
        if config.homeRouterMACs.contains(mac) {
            showFeedback("\(mac) is already registered")
            return false
        }
        updateConfig { cfg in
            cfg.homeRouterMACs.append(mac)
            if let gw = gatewayIP?.trimmingCharacters(in: .whitespacesAndNewlines), !gw.isEmpty, !cfg.homeGatewayIPs.contains(gw) {
                cfg.homeGatewayIPs.append(gw)
            }
        }
        log("Added custom home router MAC: \(mac)")
        showFeedback("Added \(mac)")
        triggerNetworkCheck(immediate: false)
        return true
    }

    func removeRouterMAC(_ mac: String) {
        updateConfig { cfg in
            cfg.homeRouterMACs.removeAll { $0 == mac }
        }
        log("Removed home router MAC: \(mac)")
        triggerNetworkCheck(immediate: false)
    }

    private func showFeedback(_ message: String) {
        statusFeedback = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            if self?.statusFeedback == message {
                self?.statusFeedback = ""
            }
        }
    }

    private func setupIPCObservers() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: IPCNotifications.reloadConfig, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            let reloaded = Config.loadOrCreate()
            self.config = reloaded
            log("Reloaded config via IPC (dimLevel=\(Int(round(reloaded.homeDimBrightness * 100)))%, awayLockAfter=\(Int(reloaded.awayIdleLockSeconds))s, homeMACs=\(reloaded.homeRouterMACs))")
            if self.isDimmed {
                if self.bridges.setBrightness(reloaded.homeDimBrightness) {
                    self.currentBrightness = reloaded.homeDimBrightness
                }
            }
            self.triggerNetworkCheck(immediate: false)
        }

        dnc.addObserver(forName: IPCNotifications.controlCommand, object: nil, queue: .main) { [weak self] note in
            guard let self = self, let cmd = note.object as? String else { return }
            log("Received IPC command: \(cmd)")
            switch cmd {
            case "pause": self.setActive(false)
            case "resume": self.setActive(true)
            case "dim": if !self.isDimmed { self.toggleDimNow() }
            case "restore": if self.isDimmed { self.toggleDimNow() }
            case "lock": self.lockNow()
            default: break
            }
        }
    }

    private func setupSignalHandlers() {
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)

        let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSrc.setEventHandler { [weak self] in
            log("Received SIGTERM, cleaning up...")
            self?.cleanup()
            exit(0)
        }
        termSrc.resume()

        let intSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSrc.setEventHandler { [weak self] in
            log("Received SIGINT, cleaning up...")
            self?.cleanup()
            exit(0)
        }
        intSrc.resume()

        signalSources = [termSrc, intSrc]
    }

    private func setupWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            log("System will sleep: restoring brightness and locking screen")
            self.restoreBrightnessIfDimmed()
            self.awake.disable()
            if !self.isPaused {
                self.bridges.lockScreenImmediate()
            }
        }

        nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            log("System did wake: re-evaluating zone")
            self.homeLostSince = nil
            self.graceRemainingSeconds = nil
            self.triggerNetworkCheck(immediate: true)
        }
    }

    private func setupNetworkObserver() {
        var context = SCDynamicStoreContext(
            version: 0,
            info: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let callback: SCDynamicStoreCallBack = { _, _, info in
            guard let info = info else { return }
            let engine = Unmanaged<HomeZoneGuardEngine>.fromOpaque(info).takeUnretainedValue()
            DispatchQueue.main.async {
                engine.triggerNetworkCheck(immediate: true)
            }
        }

        guard let store = SCDynamicStoreCreate(nil, "com.ahmadfariz.home-zone-guard" as CFString, callback, &context) else {
            log("Warning: could not create SCDynamicStore observer; relying on polling")
            return
        }

        let keys = ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"] as CFArray
        SCDynamicStoreSetNotificationKeys(store, keys, nil)
        if let runLoopSource = SCDynamicStoreCreateRunLoopSource(nil, store, 0) {
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
            self.scStore = store
        }
    }

    private func onOneSecondTick() {
        let idle = bridges.systemIdleSeconds()
        idleSeconds = idle
        if let b = bridges.getBrightness() {
            currentBrightness = b
        }

        guard !isPaused else {
            lastIdleSeconds = idle
            return
        }

        if currentZone == .home {
            handleHomeIdle(idle: idle)
        } else if currentZone == .away {
            handleAwayIdleLock(idle: idle)
        }
        lastIdleSeconds = idle

        let interval = (homeLostSince != nil || currentZone != .home)
            ? min(3.0, config.networkPollSeconds)
            : config.networkPollSeconds
        if Date().timeIntervalSince(lastNetworkCheckAt) >= interval {
            triggerNetworkCheck(immediate: false)
        }
    }

    func triggerNetworkCheck(immediate: Bool) {
        guard !isPaused, !isProbingNetwork else { return }
        isProbingNetwork = true
        lastNetworkCheckAt = Date()

        let cfg = config
        let zoneSnapshot = currentZone
        let lastRefresh = lastAwayARPRefreshAt

        probeQueue.async { [weak self] in
            guard let self = self else { return }
            let homeSet = Set(cfg.homeRouterMACs)
            var probe = probeCurrentNetwork(homeGatewayIPs: cfg.homeGatewayIPs, refreshARP: false)
            var matched = probe.routerMACs.contains { homeSet.contains($0) }
                || probe.allLocalMACs.contains { homeSet.contains($0) }
            var didRefresh = false

            if !matched {
                let shouldRefresh: Bool
                if zoneSnapshot == .home || immediate {
                    shouldRefresh = true
                } else if let last = lastRefresh {
                    shouldRefresh = Date().timeIntervalSince(last) >= 10.0
                } else {
                    shouldRefresh = true
                }
                if shouldRefresh {
                    didRefresh = true
                    probe = probeCurrentNetwork(homeGatewayIPs: cfg.homeGatewayIPs, refreshARP: true)
                    matched = probe.routerMACs.contains { homeSet.contains($0) }
                        || probe.allLocalMACs.contains { homeSet.contains($0) }
                }
            }

            DispatchQueue.main.async {
                self.isProbingNetwork = false
                if didRefresh {
                    self.lastAwayARPRefreshAt = Date()
                }
                self.applyNetworkResult(isHome: matched, probe: probe, immediateOnNetworkChange: immediate)
            }
        }
    }

    private func applyNetworkResult(isHome: Bool, probe: NetworkProbe, immediateOnNetworkChange: Bool) {
        guard !isPaused else { return }

        detectedGatewayIP = probe.gatewayIP ?? "None"
        detectedMACs = probe.routerMACs

        if isHome {
            if homeLostSince != nil {
                log("Home router re-detected during grace period (gw=\(probe.gatewayIP ?? "none"), macs=\(probe.routerMACs))")
            }
            homeLostSince = nil
            graceRemainingSeconds = nil
            if currentZone != .home {
                log("Entered HOME zone -> enabling awake assertions, disabling auto-lock (gw=\(probe.gatewayIP ?? "none"), macs=\(probe.routerMACs))")
                currentZone = .home
                awake.enable()
            }
            return
        }

        let isForeignNetwork = !probe.routerMACs.isEmpty
        let activeGrace = isForeignNetwork ? config.foreignGraceSeconds : config.offlineGraceSeconds
        let reasonLabel = isForeignNetwork ? "foreign router detected" : "network offline / router reboot"

        if currentZone == .home {
            let now = Date()
            if homeLostSince == nil {
                homeLostSince = now
                graceRemainingSeconds = Int(ceil(activeGrace))
                log("Home router not detected (\(reasonLabel); gw=\(probe.gatewayIP ?? "none"), gwMACs=\(probe.routerMACs)); starting \(Int(activeGrace))s grace period")
                return
            }
            let elapsed = now.timeIntervalSince(homeLostSince!)
            if elapsed < activeGrace {
                graceRemainingSeconds = max(1, Int(ceil(activeGrace - elapsed)))
                return
            }
            log("Left HOME zone (\(reasonLabel), grace \(Int(activeGrace))s expired) -> releasing awake assertions and locking screen immediately")
            homeLostSince = nil
            graceRemainingSeconds = nil
            currentZone = .away
            awake.disable()
            restoreBrightnessIfDimmed()
            if !bridges.isScreenLocked() {
                bridges.lockScreenImmediate()
                lastAwayLockAt = Date()
            }
            return
        }

        if currentZone == .unknown {
            log("Started in AWAY zone -> fail-closed mode active")
            currentZone = .away
            awake.disable()
            restoreBrightnessIfDimmed()
            if immediateOnNetworkChange && !bridges.isScreenLocked() {
                bridges.lockScreenImmediate()
                lastAwayLockAt = Date()
            }
        }
    }

    private func handleHomeIdle(idle: Double) {
        if isDimmed {
            let userMoved = (idle < lastIdleSeconds) || (!manualDimActive && idle < 3.0)
            if userMoved && (!manualDimActive || idle < lastIdleSeconds) {
                manualDimActive = false
                restoreBrightnessIfDimmed()
            }
        } else if idle >= config.homeIdleDimSeconds {
            if let current = bridges.getBrightness() {
                if current > max(config.homeDimBrightness + 0.02, 0.05) {
                    savedBrightness = current
                }
                if bridges.setBrightness(config.homeDimBrightness) {
                    isDimmed = true
                    currentBrightness = config.homeDimBrightness
                    log("Idle \(Int(idle))s in HOME -> dimmed brightness from \(Int(round(current * 100)))% to \(Int(round(config.homeDimBrightness * 100)))%")
                }
            }
        }

        if config.homeLockEnabled && !bridges.isScreenLocked() && idle >= config.homeIdleLockSeconds {
            if let last = lastHomeLockAt, Date().timeIntervalSince(last) < 15 { return }
            log("Idle \(Int(idle))s in HOME (homeLockEnabled=true) -> locking screen")
            restoreBrightnessIfDimmed()
            bridges.lockScreenImmediate()
            lastHomeLockAt = Date()
        }
    }

    private func restoreBrightnessIfDimmed() {
        guard isDimmed else { return }
        let target = savedBrightness ?? 0.5
        if bridges.setBrightness(target) {
            currentBrightness = target
            log("Restored brightness to \(Int(round(target * 100)))%")
        }
        isDimmed = false
    }

    private func handleAwayIdleLock(idle: Double) {
        if bridges.isScreenLocked() { return }
        if idle >= config.awayIdleLockSeconds {
            if let last = lastAwayLockAt, Date().timeIntervalSince(last) < 15 { return }
            log("Idle \(Int(idle))s in AWAY zone -> locking screen")
            bridges.lockScreenImmediate()
            lastAwayLockAt = Date()
        }
    }

    func cleanup() {
        idleTimer?.invalidate()
        restoreBrightnessIfDimmed()
        awake.disable()
    }
}

// MARK: - Settings Window Controller (Native macOS System Settings Style)

final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func open(engine: HomeZoneGuardEngine) {
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: SettingsWindowView(engine: engine))
        let win = NSWindow(contentViewController: hosting)
        win.title = "Home Zone Guard Settings"
        win.styleMask = [.titled, .closable, .miniaturizable]
        win.setContentSize(NSSize(width: 440, height: 540))
        win.center()
        win.isReleasedWhenClosed = false
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = win
    }
}

// MARK: - Native Apple Menu Bar Views

struct ControlCenterCircleButton: View {
    let symbol: String
    let title: String
    let subtitle: String
    let isActive: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(isActive ? Color.accentColor : Color.primary.opacity(isHovered ? 0.18 : 0.12))
                        .frame(width: 36, height: 36)
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(isActive ? .white : .primary)
                }
                VStack(spacing: 1) {
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

struct NativeMenuRow<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let shortcut: String?
    let action: (() -> Void)?
    @ViewBuilder let trailing: () -> Trailing

    @State private var isHovered = false

    init(
        _ title: String,
        subtitle: String? = nil,
        shortcut: String? = nil,
        action: (() -> Void)? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.shortcut = shortcut
        self.action = action
        self.trailing = trailing
    }

    var body: some View {
        Group {
            if let action = action {
                Button(action: action) {
                    rowContent
                }
                .buttonStyle(.plain)
            } else {
                rowContent
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered && action != nil ? Color.primary.opacity(0.09) : Color.clear)
        )
        .onHover { isHovered = $0 }
    }

    private var rowContent: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundColor(.primary)
                if let subtitle = subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
            Spacer()
            trailing()
            if let shortcut = shortcut {
                Text(shortcut)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}

struct MenuBarPanelView: View {
    @ObservedObject var engine: HomeZoneGuardEngine
    @Environment(\.dismiss) private var dismiss

    private var isHomeActive: Bool {
        !engine.isPaused && engine.currentZone == .home
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header (Tailscale / Wi-Fi style)
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Home Zone Guard")
                        .font(.system(size: 14, weight: .semibold))
                    Text(engine.statusSubtitle)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Toggle(
                    "",
                    isOn: Binding(
                        get: { !engine.isPaused },
                        set: { engine.setActive($0) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.regular)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Divider()
                .padding(.horizontal, 14)

            // Display-style Idle Dim Level Slider + 3 Control Center Circles
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Idle Dim Level")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(engine.config.homeDimBrightness == 0
                         ? "Off (0%)"
                         : "\(Int(round(engine.config.homeDimBrightness * 100)))%")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(.secondary)
                }

                HStack(spacing: 8) {
                    Image(systemName: "sun.min")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Slider(
                        value: Binding(
                            get: { Double(engine.config.homeDimBrightness) * 100.0 },
                            set: { val in
                                engine.updateConfig { $0.homeDimBrightness = Float(round(val) / 100.0) }
                            }
                        ),
                        in: 0...50,
                        step: 1
                    )
                    Image(systemName: "sun.max")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }

                HStack(spacing: 8) {
                    ControlCenterCircleButton(
                        symbol: "moon.fill",
                        title: "Dim Now",
                        subtitle: engine.isDimmed ? "On" : "Off",
                        isActive: engine.isDimmed
                    ) {
                        engine.toggleDimNow()
                    }

                    ControlCenterCircleButton(
                        symbol: "lock.fill",
                        title: "Lock Now",
                        subtitle: "Screen",
                        isActive: false
                    ) {
                        dismiss()
                        engine.lockNow()
                    }

                    ControlCenterCircleButton(
                        symbol: "shield.lefthalf.filled",
                        title: "Home Lock",
                        subtitle: engine.config.homeLockEnabled ? "On" : "Off",
                        isActive: engine.config.homeLockEnabled
                    ) {
                        engine.updateConfig { $0.homeLockEnabled.toggle() }
                    }
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()
                .padding(.horizontal, 14)

            // Current Network Section (Wi-Fi style)
            VStack(alignment: .leading, spacing: 6) {
                Text("Current Network")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 10)

                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(isHomeActive ? Color.accentColor : Color.primary.opacity(0.14))
                            .frame(width: 28, height: 28)
                        Image(systemName: isHomeActive ? "house.fill" : "wifi")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(isHomeActive ? .white : .primary)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(engine.detectedGatewayIP)
                            .font(.system(size: 13, weight: .medium))
                        Text(engine.detectedMACs.isEmpty ? "No router detected" : engine.detectedMACs.joined(separator: ", "))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Image(systemName: isHomeActive ? "checkmark.shield.fill" : "lock.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 8)

            Divider()
                .padding(.horizontal, 14)

            // Timers Section (Clean Apple Menu Pickers)
            VStack(spacing: 2) {
                HStack {
                    Text("Dim After Idle")
                        .font(.system(size: 13))
                    Spacer()
                    Menu {
                        ForEach([30, 60, 180, 300, 600], id: \.self) { sec in
                            Button(formatDuration(sec)) {
                                engine.updateConfig { $0.homeIdleDimSeconds = Double(sec) }
                            }
                        }
                        Divider()
                        Button("Custom…") {
                            dismiss()
                            SettingsWindowController.shared.open(engine: engine)
                        }
                    } label: {
                        Text(formatDuration(Int(engine.config.homeIdleDimSeconds)))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)

                HStack {
                    Text("Away Lock After")
                        .font(.system(size: 13))
                    Spacer()
                    Menu {
                        ForEach([15, 30, 60, 120, 300], id: \.self) { sec in
                            Button(formatDuration(sec)) {
                                engine.updateConfig { $0.awayIdleLockSeconds = Double(sec) }
                            }
                        }
                        Divider()
                        Button("Custom…") {
                            dismiss()
                            SettingsWindowController.shared.open(engine: engine)
                        }
                    } label: {
                        Text(formatDuration(Int(engine.config.awayIdleLockSeconds)))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)

            Divider()
                .padding(.horizontal, 14)

            // Footer Menu Rows (Tailscale / Grammarly style)
            VStack(spacing: 2) {
                NativeMenuRow("Settings…", shortcut: "⌘,") {
                    dismiss()
                    SettingsWindowController.shared.open(engine: engine)
                }
                NativeMenuRow("Lock Screen Settings…") {
                    dismiss()
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Divider()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 2)
                NativeMenuRow("Quit", shortcut: "⌘Q") {
                    engine.cleanup()
                    NSApp.terminate(nil)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
        }
        .frame(width: 292)
    }
}

// MARK: - Native macOS Settings Window View

struct SettingsWindowView: View {
    @ObservedObject var engine: HomeZoneGuardEngine
    @State private var customMAC: String = ""
    @State private var customGateway: String = ""

    var body: some View {
        Form {
            Section("Display & Idle Timers") {
                HStack {
                    Text("Idle Dim Level")
                    Spacer()
                    Text(engine.config.homeDimBrightness == 0
                         ? "Off (0%)"
                         : "\(Int(round(engine.config.homeDimBrightness * 100)))%")
                        .monospacedDigit()
                        .foregroundColor(.secondary)
                    Button("Test 2s") {
                        engine.testDimBriefly()
                    }
                    .controlSize(.small)
                }
                Slider(
                    value: Binding(
                        get: { Double(engine.config.homeDimBrightness) * 100.0 },
                        set: { val in
                            engine.updateConfig { $0.homeDimBrightness = Float(round(val) / 100.0) }
                        }
                    ),
                    in: 0...50,
                    step: 1
                )

                HStack {
                    Text("Dim After Idle (Home)")
                    Spacer()
                    TextField(
                        "Seconds",
                        value: Binding(
                            get: { Int(engine.config.homeIdleDimSeconds) },
                            set: { val in engine.updateConfig { $0.homeIdleDimSeconds = Double(val) } }
                        ),
                        format: .number
                    )
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
                    .multilineTextAlignment(.trailing)
                    Text("sec")
                        .foregroundColor(.secondary)
                }

                HStack {
                    Text("Lock After Idle (Away)")
                    Spacer()
                    TextField(
                        "Seconds",
                        value: Binding(
                            get: { Int(engine.config.awayIdleLockSeconds) },
                            set: { val in engine.updateConfig { $0.awayIdleLockSeconds = Double(val) } }
                        ),
                        format: .number
                    )
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
                    .multilineTextAlignment(.trailing)
                    Text("sec")
                        .foregroundColor(.secondary)
                }

                Toggle(
                    "Enable Auto-Lock at Home",
                    isOn: Binding(
                        get: { engine.config.homeLockEnabled },
                        set: { val in engine.updateConfig { $0.homeLockEnabled = val } }
                    )
                )

                if engine.config.homeLockEnabled {
                    HStack {
                        Text("Lock After Idle (Home)")
                        Spacer()
                        TextField(
                            "Seconds",
                            value: Binding(
                                get: { Int(engine.config.homeIdleLockSeconds) },
                                set: { val in engine.updateConfig { $0.homeIdleLockSeconds = Double(val) } }
                            ),
                            format: .number
                        )
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 72)
                        .multilineTextAlignment(.trailing)
                        Text("sec")
                            .foregroundColor(.secondary)
                    }
                }
            }

            Section("Grace Periods") {
                HStack {
                    Text("Foreign Router Grace")
                    Spacer()
                    TextField(
                        "Seconds",
                        value: Binding(
                            get: { Int(engine.config.foreignGraceSeconds) },
                            set: { val in engine.updateConfig { $0.foreignGraceSeconds = Double(val) } }
                        ),
                        format: .number
                    )
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
                    .multilineTextAlignment(.trailing)
                    Text("sec")
                        .foregroundColor(.secondary)
                }

                HStack {
                    Text("Offline / Reboot Grace")
                    Spacer()
                    TextField(
                        "Seconds",
                        value: Binding(
                            get: { Int(engine.config.offlineGraceSeconds) },
                            set: { val in engine.updateConfig { $0.offlineGraceSeconds = Double(val) } }
                        ),
                        format: .number
                    )
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
                    .multilineTextAlignment(.trailing)
                    Text("sec")
                        .foregroundColor(.secondary)
                }
            }

            Section("Home Routers") {
                ForEach(engine.config.homeRouterMACs, id: \.self) { mac in
                    HStack {
                        Image(systemName: "wifi.router")
                            .foregroundColor(.secondary)
                        Text(mac)
                            .font(.system(.body, design: .monospaced))
                        Spacer()
                        if engine.config.homeRouterMACs.count > 1 {
                            Button("Remove", role: .destructive) {
                                engine.removeRouterMAC(mac)
                            }
                            .controlSize(.small)
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("MAC (aa:bb:cc:dd:ee:ff)", text: $customMAC)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                    TextField("Gateway IP (optional)", text: $customGateway)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 130)
                        .font(.system(.body, design: .monospaced))
                    Button("Add") {
                        if engine.addCustomRouterMAC(customMAC, gatewayIP: customGateway) {
                            customMAC = ""
                            customGateway = ""
                        }
                    }
                    .disabled(customMAC.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                HStack {
                    Button("Add Current Router") {
                        engine.addCurrentRouter()
                    }
                    Spacer()
                    Button("View Log…") {
                        NSWorkspace.shared.open(Config.logURL)
                    }
                }

                if !engine.statusFeedback.isEmpty {
                    Text(engine.statusFeedback)
                        .font(.caption)
                        .foregroundColor(.accentColor)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 540)
    }
}

// MARK: - SwiftUI MenuBarExtra App

struct HomeZoneGuardApp: App {
    @StateObject private var engine = HomeZoneGuardEngine.shared

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
        HomeZoneGuardEngine.shared.startIfNeeded()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanelView(engine: engine)
        } label: {
            Image(systemName: engine.menuBarSymbol)
        }
        .menuBarExtraStyle(.window)
    }
}

// MARK: - CLI & Entrypoint

struct StatusOutput: Codable {
    let zone: String
    let gatewayIP: String?
    let detectedMACs: [String]
    let idleSeconds: Double
    let brightnessPercent: Int?
    let screenLocked: Bool
    let configPath: String
    let config: Config
}

func printJSON<T: Encodable>(_ value: T) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(value), let str = String(data: data, encoding: .utf8) {
        print(str)
    }
}

func notifyLiveAppReload() {
    DistributedNotificationCenter.default().postNotificationName(
        IPCNotifications.reloadConfig,
        object: nil,
        userInfo: nil,
        deliverImmediately: true
    )
}

func sendLiveAppCommand(_ cmd: String) {
    DistributedNotificationCenter.default().postNotificationName(
        IPCNotifications.controlCommand,
        object: cmd,
        userInfo: nil,
        deliverImmediately: true
    )
}

func flagValue(_ args: [String], _ flag: String) -> String? {
    guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
    return args[idx + 1]
}

let args = CommandLine.arguments
let subcommand = args.count > 1 ? args[1] : "menubar"
let wantJSON = args.contains("--json")
let config = Config.loadOrCreate()

switch subcommand {
case "status":
    let probe = probeCurrentNetwork(homeGatewayIPs: config.homeGatewayIPs, refreshARP: false)
    let homeSet = Set(config.homeRouterMACs)
    let isHome = probe.routerMACs.contains { homeSet.contains($0) } || probe.allLocalMACs.contains { homeSet.contains($0) }
    let idle = SystemBridges.shared.systemIdleSeconds()
    let brightnessPct = SystemBridges.shared.getBrightness().map { Int(round($0 * 100)) }
    let locked = SystemBridges.shared.isScreenLocked()

    if wantJSON {
        printJSON(StatusOutput(
            zone: isHome ? "HOME" : "AWAY",
            gatewayIP: probe.gatewayIP,
            detectedMACs: probe.routerMACs,
            idleSeconds: (idle * 10).rounded() / 10,
            brightnessPercent: brightnessPct,
            screenLocked: locked,
            configPath: Config.configURL.path,
            config: config
        ))
    } else {
        print("Zone:             \(isHome ? "HOME (safe)" : "AWAY (locked/fail-closed)")")
        print("Gateway IP:       \(probe.gatewayIP ?? "none")")
        print("Detected MACs:    \(probe.routerMACs.isEmpty ? "none" : probe.routerMACs.joined(separator: ", "))")
        print("Home MACs:        \(config.homeRouterMACs.joined(separator: ", "))")
        print("Home Gateways:    \(config.homeGatewayIPs.joined(separator: ", "))")
        print("Idle Seconds:     \(String(format: "%.1f", idle))s")
        print("Brightness:       \(brightnessPct.map { "\($0)%" } ?? "unavailable")")
        print("Dim Level:        \(Int(round(config.homeDimBrightness * 100)))%")
        print("Away Lock After:  \(Int(config.awayIdleLockSeconds))s")
        print("Home Lock After:  \(config.homeLockEnabled ? "\(Int(config.homeIdleLockSeconds))s" : "off")")
        print("Screen Locked:    \(locked)")
        print("Config File:      \(Config.configURL.path)")
    }

case "config":
    let action = args.count > 2 ? args[2] : "get"
    switch action {
    case "get":
        printJSON(config)
    case "set":
        var updated = config
        if let v = flagValue(args, "--dim-brightness"), let pct = Float(v) {
            let normalized = pct > 1.0 ? pct / 100.0 : pct
            updated.homeDimBrightness = max(0.0, min(0.5, normalized))
        }
        if let v = flagValue(args, "--dim-after"), let s = Double(v) {
            updated.homeIdleDimSeconds = max(10, s)
        }
        if let v = flagValue(args, "--away-lock-after"), let s = Double(v) {
            updated.awayIdleLockSeconds = max(10, s)
        }
        if let v = flagValue(args, "--home-lock-enabled") {
            updated.homeLockEnabled = (v.lowercased() == "true" || v == "1" || v.lowercased() == "on")
        }
        if let v = flagValue(args, "--home-lock-after"), let s = Double(v) {
            updated.homeIdleLockSeconds = max(15, s)
        }
        if let v = flagValue(args, "--foreign-grace"), let s = Double(v) {
            updated.foreignGraceSeconds = max(1, s)
        }
        if let v = flagValue(args, "--offline-grace"), let s = Double(v) {
            updated.offlineGraceSeconds = max(10, s)
        }
        if let v = flagValue(args, "--network-poll"), let s = Double(v) {
            updated.networkPollSeconds = max(2, s)
        }
        Config.save(updated)
        notifyLiveAppReload()
        if wantJSON {
            printJSON(updated)
        } else {
            print("Config updated and live Menu Bar app notified.")
            printJSON(updated)
        }
    default:
        fputs("Usage: home-zone-guard config [get|set --dim-brightness <0-50> --dim-after <sec> --away-lock-after <sec> --home-lock-enabled <true|false> --home-lock-after <sec> --foreign-grace <sec> --offline-grace <sec> --network-poll <sec>]\n", stderr)
        exit(1)
    }

case "router":
    let action = args.count > 2 ? args[2] : "list"
    switch action {
    case "list":
        if wantJSON {
            printJSON(["homeRouterMACs": config.homeRouterMACs, "homeGatewayIPs": config.homeGatewayIPs])
        } else {
            print("Home Router MACs: \(config.homeRouterMACs.joined(separator: ", "))")
            print("Home Gateway IPs: \(config.homeGatewayIPs.joined(separator: ", "))")
        }
    case "add":
        guard args.count > 3 else {
            fputs("Usage: home-zone-guard router add <mac> [--gateway <ip>]\n", stderr)
            exit(1)
        }
        let raw = args[3]
        guard isValidMAC(raw) else {
            fputs("Error: invalid MAC address '\(raw)' (expected format aa:bb:cc:dd:ee:ff)\n", stderr)
            exit(1)
        }
        let mac = normalizeMAC(raw)
        var updated = config
        if !updated.homeRouterMACs.contains(mac) {
            updated.homeRouterMACs.append(mac)
        }
        if let gw = flagValue(args, "--gateway"), !gw.isEmpty, !updated.homeGatewayIPs.contains(gw) {
            updated.homeGatewayIPs.append(gw)
        }
        Config.save(updated)
        notifyLiveAppReload()
        if wantJSON {
            printJSON(updated)
        } else {
            print("Added MAC \(mac). Active homeRouterMACs: \(updated.homeRouterMACs.joined(separator: ", "))")
        }
    case "remove":
        guard args.count > 3 else {
            fputs("Usage: home-zone-guard router remove <mac>\n", stderr)
            exit(1)
        }
        let mac = normalizeMAC(args[3])
        var updated = config
        updated.homeRouterMACs.removeAll { $0 == mac }
        Config.save(updated)
        notifyLiveAppReload()
        if wantJSON {
            printJSON(updated)
        } else {
            print("Removed MAC \(mac). Active homeRouterMACs: \(updated.homeRouterMACs.joined(separator: ", "))")
        }
    case "add-current":
        let probe = probeCurrentNetwork(homeGatewayIPs: config.homeGatewayIPs, refreshARP: true)
        guard !probe.routerMACs.isEmpty else {
            fputs("Error: no router MAC detected on current default gateway\n", stderr)
            exit(1)
        }
        var updated = config
        for mac in probe.routerMACs where !updated.homeRouterMACs.contains(mac) {
            updated.homeRouterMACs.append(mac)
        }
        if let gw = probe.gatewayIP, !gw.isEmpty, !updated.homeGatewayIPs.contains(gw) {
            updated.homeGatewayIPs.append(gw)
        }
        Config.save(updated)
        notifyLiveAppReload()
        if wantJSON {
            printJSON(updated)
        } else {
            print("Updated homeRouterMACs: \(updated.homeRouterMACs.joined(separator: ", "))")
        }
    default:
        fputs("Usage: home-zone-guard router [list|add <mac> [--gateway <ip>]|remove <mac>|add-current]\n", stderr)
        exit(1)
    }

case "control":
    let cmd = args.count > 2 ? args[2] : ""
    guard ["pause", "resume", "dim", "restore", "lock"].contains(cmd) else {
        fputs("Usage: home-zone-guard control [pause|resume|dim|restore|lock]\n", stderr)
        exit(1)
    }
    sendLiveAppCommand(cmd)
    if wantJSON {
        struct ControlOutput: Codable { let ok: Bool; let command: String }
        printJSON(ControlOutput(ok: true, command: cmd))
    } else {
        print("Sent command '\(cmd)' to running Home Zone Guard.")
    }

case "test-dim":
    guard let original = SystemBridges.shared.getBrightness() else {
        fputs("Error: DisplayServicesGetBrightness failed\n", stderr)
        exit(1)
    }
    print("Original brightness: \(Int(round(original * 100)))% -> dimming to \(Int(round(config.homeDimBrightness * 100)))% for 2s...")
    let ok1 = SystemBridges.shared.setBrightness(config.homeDimBrightness)
    Thread.sleep(forTimeInterval: 2.0)
    let ok2 = SystemBridges.shared.setBrightness(original)
    print("Restored brightness: \(Int(round(original * 100)))% (dimOK=\(ok1), restoreOK=\(ok2))")
    exit(ok1 && ok2 ? 0 : 1)

case "test-lock":
    print("Locking screen immediately...")
    SystemBridges.shared.lockScreenImmediate()

case "add-current-router":
    let probe = probeCurrentNetwork(homeGatewayIPs: config.homeGatewayIPs, refreshARP: true)
    guard !probe.routerMACs.isEmpty else {
        fputs("Error: no router MAC detected on current default gateway\n", stderr)
        exit(1)
    }
    var updated = config
    for mac in probe.routerMACs where !updated.homeRouterMACs.contains(mac) {
        updated.homeRouterMACs.append(mac)
    }
    if let gw = probe.gatewayIP, !gw.isEmpty, !updated.homeGatewayIPs.contains(gw) {
        updated.homeGatewayIPs.append(gw)
    }
    Config.save(updated)
    notifyLiveAppReload()
    print("Updated homeRouterMACs: \(updated.homeRouterMACs.joined(separator: ", "))")
    print("Updated homeGatewayIPs: \(updated.homeGatewayIPs.joined(separator: ", "))")

case "menubar", "run":
    HomeZoneGuardApp.main()

default:
    print("""
    Usage: home-zone-guard <command> [options]
      menubar                       Run the Menu Bar app (default)
      status [--json]               Show current zone, router, idle, brightness, and config
      config get                    Print current config JSON
      config set [flags] [--json]   Update settings and hot-reload live Menu Bar app:
        --dim-brightness <0-50>     Dim brightness percentage (0 = backlight off)
        --dim-after <sec>           Idle seconds before dimming in HOME
        --away-lock-after <sec>     Idle seconds before auto-lock in AWAY
        --home-lock-enabled <bool>  Enable/disable optional auto-lock in HOME
        --home-lock-after <sec>     Idle seconds before auto-lock in HOME (if enabled)
        --foreign-grace <sec>       Grace seconds when foreign router detected
        --offline-grace <sec>       Grace seconds when offline / router rebooting
        --network-poll <sec>        Network polling interval in HOME
      router list [--json]          List registered home router MACs & gateways
      router add <mac> [--gateway <ip>] [--json]
      router remove <mac> [--json]
      router add-current [--json]   Add currently connected router MAC
      control <pause|resume|dim|restore|lock> [--json]
      test-dim                      Test configured dim brightness for 2s
      test-lock                     Lock screen immediately
    """)
    exit(1)
}
