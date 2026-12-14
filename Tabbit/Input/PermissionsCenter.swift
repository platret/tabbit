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

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var pollingClients = 0
    @ObservationIgnored private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Input")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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
        update(.accessibility, to: AXIsProcessTrusted())
        update(.inputMonitoring, to: CGPreflightListenEventAccess())
        update(.screenRecording, to: CGPreflightScreenCaptureAccess())
    }

    /// Shows the system prompt if possible, otherwise opens the right System Settings pane.
    /// macOS shows each prompt only once, so later requests go straight to System Settings.
    func request(_ kind: PermissionKind) {
        refresh()
        guard !isGranted(kind) else { return }
        let askedKey = Self.askedKey(kind)
        guard !defaults.bool(forKey: askedKey) else {
            openSystemSettings(kind)
            return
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
