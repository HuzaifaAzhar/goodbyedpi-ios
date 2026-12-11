import Foundation
import NetworkExtension
import SwiftUI

@MainActor
final class TunnelController: ObservableObject {
    @Published private(set) var status: NEVPNStatus = .invalid
    @Published private(set) var errorMessage: String?
    @Published private(set) var sent: UInt64 = 0
    @Published private(set) var received: UInt64 = 0
    @Published private(set) var connectedSince: Date?
    /// Settings the running tunnel was started with; differs from `settings` after an edit.
    @Published private(set) var activeSettings: TunnelSettings?

    @Published var settings: TunnelSettings {
        didSet { save(settings) }
    }

    private var manager: NETunnelProviderManager?
    private var statusObserver: NSObjectProtocol?
    private var statsTimer: Timer?
    /// True from startVPNTunnel until the tunnel reports connected.
    private var awaitingStart = false

    private static let settingsKey = "tunnelSettings"
    private static var tunnelBundleID: String { (Bundle.main.bundleIdentifier ?? "com.huzaifa.goodbyedpi") + ".tunnel" }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let saved = try? JSONDecoder().decode(TunnelSettings.self, from: data) {
            settings = saved
        } else {
            settings = TunnelSettings()
        }
        Task { await load() }
    }

    var isOn: Bool { status == .connected }
    var isBusy: Bool { [.connecting, .disconnecting, .reasserting].contains(status) }
    var needsReconnect: Bool { isOn && activeSettings != nil && activeSettings != settings }

    // MARK: - Actions

    func toggle() {
        switch status {
        case .connected, .connecting, .reasserting: disconnect()
        default: Task { await connect() }
        }
    }

    func connect() async {
        errorMessage = nil
        Shared.groupDefaults.removeObject(forKey: Shared.lastErrorKey)
        if settings.arguments.trimmingCharacters(in: .whitespaces).isEmpty {
            errorMessage = "Add byedpi arguments, for example --split 2."
            return
        }
        do {
            let manager = try await preparedManager()
            awaitingStart = true
            try manager.connection.startVPNTunnel()
            activeSettings = settings
        } catch {
            awaitingStart = false
            errorMessage = "Couldn't start the VPN: \(error.localizedDescription)"
        }
    }

    func disconnect() {
        manager?.connection.stopVPNTunnel()
    }

    func reconnect() {
        guard let manager else { return }
        manager.connection.stopVPNTunnel()
        Task {
            // Wait for the old tunnel to finish before starting with the new settings.
            for _ in 0..<40 where manager.connection.status != .disconnected {
                try? await Task.sleep(for: .milliseconds(100))
            }
            await connect()
        }
    }

    // MARK: - Manager

    private func load() async {
        let managers = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
        if let existing = managers.first {
            attach(existing)
            if let proto = existing.protocolConfiguration as? NETunnelProviderProtocol,
               existing.connection.status == .connected {
                activeSettings = TunnelSettings(providerConfiguration: proto.providerConfiguration)
            }
        } else {
            status = .disconnected
        }
    }

    /// Creates the VPN profile on first use (iOS asks to allow it once) and writes the current settings.
    private func preparedManager() async throws -> NETunnelProviderManager {
        let manager = self.manager ?? NETunnelProviderManager()
        let proto = (manager.protocolConfiguration as? NETunnelProviderProtocol) ?? NETunnelProviderProtocol()
        proto.providerBundleIdentifier = Self.tunnelBundleID
        proto.serverAddress = "On-device"
        proto.providerConfiguration = settings.providerConfiguration()
        proto.disconnectOnSleep = false
        manager.protocolConfiguration = proto
        manager.localizedDescription = "GoodbyeDPI"
        manager.isEnabled = true
        try await manager.saveToPreferences()
        // Reload so the connection object reflects the saved profile.
        try await manager.loadFromPreferences()
        attach(manager)
        return manager
    }

    private func attach(_ manager: NETunnelProviderManager) {
        self.manager = manager
        if let statusObserver { NotificationCenter.default.removeObserver(statusObserver) }
        statusObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange, object: manager.connection, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.statusChanged() }
        }
        statusChanged()
    }

    private func statusChanged() {
        guard let connection = manager?.connection else { return }
        status = connection.status
        connectedSince = status == .connected ? (connection.connectedDate ?? Date()) : nil

        if status == .connected {
            awaitingStart = false
            startStats()
        } else {
            stopStats()
        }
        if status == .disconnected {
            activeSettings = nil
            if awaitingStart {
                awaitingStart = false
                errorMessage = Shared.groupDefaults.string(forKey: Shared.lastErrorKey)
                    ?? "The VPN stopped while starting. Check the arguments and try again."
            }
        }
    }

    // MARK: - Traffic

    private func startStats() {
        guard statsTimer == nil else { return }
        pollStats()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollStats() }
        }
    }

    private func stopStats() {
        statsTimer?.invalidate()
        statsTimer = nil
        sent = 0
        received = 0
    }

    private func pollStats() {
        guard let session = manager?.connection as? NETunnelProviderSession else { return }
        try? session.sendProviderMessage(Shared.statsMessage) { [weak self] data in
            guard let data, data.count >= 32 else { return }
            let values = (0..<4).map { i in
                data.subdata(in: i * 8..<(i + 1) * 8).withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
            }
            Task { @MainActor in
                // hev counts from the tunnel's side: tx = to apps, rx = from apps.
                self?.received = values[1]
                self?.sent = values[3]
            }
        }
    }

    private func save(_ settings: TunnelSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.settingsKey)
        }
    }
}
