import AppKit
import ApplicationServices
import Observation
import os

enum PermissionKind: String, CaseIterable, Identifiable {
    case accessibility, inputMonitoring, screenRecording
    var id: String { rawValue }

    /// Anchor of the matching pane in System Settings > Privacy & Security.
    var settingsAnchor: String {
        switch self {
        case .accessibility: return "Privacy_Accessibility"
        case .inputMonitoring: return "Privacy_ListenEvent"
        case .screenRecording: return "Privacy_ScreenCapture"
        }
    }

    var settingsURL: URL {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?\(settingsAnchor)")!
    }

    /// Service name understood by `tccutil reset`.
    var tccService: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .inputMonitoring: return "ListenEvent"
        case .screenRecording: return "ScreenCapture"
        }
    }
}

/// What `PermissionsCenter.request(_:)` did.
enum PermissionRequestOutcome: Equatable {
    /// The permission was already on (or came on during the request): nothing was shown.
    case alreadyGranted
    /// macOS showed its own one-time prompt, which offers to open System Settings.
    case showedSystemPrompt
    /// System Settings opened on the permission's pane in Privacy & Security.
    case openedSystemSettings
}

/// When to offer "Restart Tabbit": both required switches are on, yet this process cannot use them, either
/// because the event tap still fails to start or because Input Monitoring was switched on while it ran.
enum RestartAdvice {
    static func isNeeded(accessibility: Bool, inputMonitoring: Bool, eventTapRunning: Bool?,
                         inputMonitoringGrantedWhileRunning: Bool) -> Bool {
        guard accessibility && inputMonitoring else { return false }
        return eventTapRunning == false || inputMonitoringGrantedWhileRunning
    }
}

/// Live status of the three privacy permissions, plus grant / reset helpers.
@MainActor
@Observable
final class PermissionsCenter {
    static let shared = PermissionsCenter()

    private(set) var accessibility = false
    private(set) var inputMonitoring = false
    private(set) var screenRecording = false

    /// Called after `refresh()` notices a permission flip, e.g. to start the event tap once it may.
    @ObservationIgnored var onChange: ((PermissionKind, Bool) -> Void)?

    /// Whether the key watcher (the event tap) is running, as last reported by `eventTapProbe`. nil until
    /// something reports it (unit tests, review renders): unknown never asks for a restart on its own.
    private(set) var eventTapRunning: Bool?
    /// True when Input Monitoring was switched on while this process was running. macOS only lets a process
    /// use it after a fresh start (System Settings offers "Quit & Reopen" for exactly this).
    private(set) var inputMonitoringGrantedWhileRunning = false
    /// Asked after every `refresh()`: is the event tap running? Set by AppServices.
    @ObservationIgnored var eventTapProbe: (() -> Bool)?

    /// Both switches are on in System Settings, but Tabbit cannot use them until it starts again.
    var needsRestart: Bool {
        RestartAdvice.isNeeded(accessibility: accessibility, inputMonitoring: inputMonitoring,
                               eventTapRunning: eventTapRunning,
                               inputMonitoringGrantedWhileRunning: inputMonitoringGrantedWhileRunning)
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let read: (PermissionKind) -> Bool
    /// False until the first `refresh()`: what it reads is how things were at launch, not a fresh grant.
    @ObservationIgnored private var hasReadOnce = false
    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var pollingClients = 0
    @ObservationIgnored private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Input")

    /// `read` reports a permission's live state (the system's by default; tests pass their own).
    init(defaults: UserDefaults = .standard, read: ((PermissionKind) -> Bool)? = nil) {
        self.defaults = defaults
        self.read = read ?? Self.systemState
    }

    nonisolated static func systemState(_ kind: PermissionKind) -> Bool {
        switch kind {
        case .accessibility: return AXIsProcessTrusted()
        case .inputMonitoring: return CGPreflightListenEventAccess()
        case .screenRecording: return CGPreflightScreenCaptureAccess()
        }
    }

    func isGranted(_ kind: PermissionKind) -> Bool {
        switch kind {
        case .accessibility: return accessibility
        case .inputMonitoring: return inputMonitoring
        case .screenRecording: return screenRecording
        }
    }

    /// The two required ones.
    var hasRequired: Bool { accessibility && inputMonitoring }

    func refresh() {
        for kind in PermissionKind.allCases { update(kind, to: read(kind)) }
        hasReadOnce = true
        if let eventTapProbe { noteEventTap(running: eventTapProbe()) }
    }

    /// Records whether the event tap is running (AppServices reports it after starting or retrying the tap).
    func noteEventTap(running: Bool) {
        if eventTapRunning != running { eventTapRunning = running }
    }

    /// Shows the system prompt if possible, otherwise opens the right System Settings pane.
    /// macOS shows each prompt only once, so later requests go straight to System Settings.
    @discardableResult
    func request(_ kind: PermissionKind) -> PermissionRequestOutcome {
        refresh()
        guard !isGranted(kind) else { return .alreadyGranted }
        let askedKey = Self.askedKey(kind)
        guard !defaults.bool(forKey: askedKey) else {
            openSystemSettings(kind)
            return .openedSystemSettings
        }
        defaults.set(true, forKey: askedKey)
        switch kind {
        case .accessibility:
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        case .inputMonitoring:
            _ = CGRequestListenEventAccess()
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        }
        refresh()
        return isGranted(kind) ? .alreadyGranted : .showedSystemPrompt
    }

    func openSystemSettings(_ kind: PermissionKind) {
        NSWorkspace.shared.open(kind.settingsURL)
    }

    /// Re-checks every second while a screen that shows permission status is visible.
    /// Calls nest: every `startPolling()` needs a matching `stopPolling()`.
    func startPolling() {
        pollingClients += 1
        guard pollTimer == nil else { return }
        refresh()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func stopPolling() {
        pollingClients = max(0, pollingClients - 1)
        guard pollingClients == 0 else { return }
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// Resets Tabbit's privacy grants (tccutil) so the user can grant them again.
    func resetAll() {
        let bundleID = Bundle.main.bundleIdentifier ?? Brand.bundleID
        for kind in PermissionKind.allCases { defaults.removeObject(forKey: Self.askedKey(kind)) }
        let logger = logger
        Task.detached(priority: .userInitiated) {
            for kind in PermissionKind.allCases {
                let status = Self.runTCCReset(service: kind.tccService, bundleID: bundleID)
                if status != 0 {
                    logger.error("tccutil reset \(kind.tccService, privacy: .public) exited with \(status)")
                }
            }
            await MainActor.run { self.refresh() }
        }
    }

    // MARK: Private

    private func update(_ kind: PermissionKind, to granted: Bool) {
        guard isGranted(kind) != granted else { return }
        switch kind {
        case .accessibility: accessibility = granted
        case .inputMonitoring: inputMonitoring = granted
        case .screenRecording: screenRecording = granted
        }
        if kind == .inputMonitoring {
            // Switched on after launch: this process needs a restart to use it. Switched off: nothing to restart for.
            inputMonitoringGrantedWhileRunning = granted && hasReadOnce
        }
        logger.info("Permission \(kind.rawValue, privacy: .public) is now \(granted ? "granted" : "missing", privacy: .public)")
        onChange?(kind, granted)
    }

    private static func askedKey(_ kind: PermissionKind) -> String { "permissions.asked.\(kind.rawValue)" }

    /// Returns the exit status, or -1 if tccutil could not be launched.
    private nonisolated static func runTCCReset(service: String, bundleID: String) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", service, bundleID]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return -1
        }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
