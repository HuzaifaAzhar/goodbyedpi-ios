import Foundation
import NetworkExtension

/// All traffic goes into the utun interface -> hev-socks5-tunnel -> byedpi (a local SOCKS5 proxy)
/// -> the real network. byedpi splits the first packet of each connection, which is what
/// GoodbyeDPI does on Windows. The extension's own sockets bypass the tunnel, so byedpi's
/// outgoing connections reach the network directly.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private static let proxyPort = 19080
    private static let mtu = 8500

    private var byedpiThread: Thread?
    private var hevThread: Thread?
    private let byedpiExit = ExitBox()

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let proto = protocolConfiguration as? NETunnelProviderProtocol
        let settings = TunnelSettings(providerConfiguration: proto?.providerConfiguration) ?? TunnelSettings()
        Shared.groupDefaults.removeObject(forKey: Shared.lastErrorKey)

        // If this fails, the tunnel still works without fakes, and the app shows why.
        if settings.fakePackets { gdpi_fake_start(Shared.rawSocketPath ?? "") }

        // 1. byedpi
        var argv = ["ciadpi", "--ip", "127.0.0.1", "--port", String(Self.proxyPort)]
        if settings.blockUDP { argv.append("--no-udp") }
        argv += Shared.splitArguments(settings.arguments)
        startByedpi(argv)

        // Bad arguments make byedpi return almost at once; give it a moment to fail.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            if let status = self.byedpiExit.value {
                let message = "byedpi stopped at launch (status \(status)). Check the arguments: \(settings.arguments)"
                self.fail(message, completionHandler)
                return
            }

            // 2. Route everything into the tunnel.
            self.setTunnelNetworkSettings(Self.networkSettings(for: settings)) { error in
                if let error {
                    gdpi_byedpi_stop()
                    self.fail("Couldn't apply the VPN settings: \(error.localizedDescription)", completionHandler)
                    return
                }

                // 3. tun -> SOCKS5
                let fd = gdpi_tun_fd()
                guard fd >= 0 else {
                    gdpi_byedpi_stop()
                    self.fail("Couldn't find the tunnel interface.", completionHandler)
                    return
                }
                self.startHev(fd: fd)
                completionHandler(nil)
            }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        hev_socks5_tunnel_quit()
        gdpi_byedpi_stop()
        completionHandler()
        // byedpi keeps its state in globals; a fresh process is the clean way to start again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        guard messageData == Shared.statsMessage else { completionHandler?(nil); return }
        var txPackets = 0, txBytes = 0, rxPackets = 0, rxBytes = 0
        hev_socks5_tunnel_stats(&txPackets, &txBytes, &rxPackets, &rxBytes)
        var fakeState: UInt64 = 0, fakesSent: UInt64 = 0, fakeError: UInt64 = 0
        gdpi_fake_status(&fakeState, &fakesSent, &fakeError)
        var values = [UInt64(txPackets), UInt64(txBytes), UInt64(rxPackets), UInt64(rxBytes),
                      fakeState, fakesSent, fakeError].map(\.littleEndian)
        completionHandler?(Data(bytes: &values, count: values.count * MemoryLayout<UInt64>.size))
    }

    // MARK: - Engines

    private func startByedpi(_ args: [String]) {
        let exitBox = byedpiExit
        let thread = Thread {
            // Leaked on purpose: byedpi keeps pointers into argv, and the process exits on stop.
            var cArgs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
            cArgs.append(nil)
            let status = cArgs.withUnsafeMutableBufferPointer { buffer in
                gdpi_byedpi_run(Int32(args.count), buffer.baseAddress)
            }
            exitBox.value = Int(status)
        }
        thread.name = "byedpi"
        thread.stackSize = 1 << 20
        thread.start()
        byedpiThread = thread
    }

    private func startHev(fd: Int32) {
        let config = """
        tunnel:
          mtu: \(Self.mtu)
        socks5:
          port: \(Self.proxyPort)
          address: 127.0.0.1
          udp: 'udp'
        misc:
          task-stack-size: 24576
          tcp-buffer-size: 16384
          connect-timeout: 10000
          log-level: error
        """
        let thread = Thread {
            let bytes = Array(config.utf8)
            _ = bytes.withUnsafeBufferPointer { buffer in
                hev_socks5_tunnel_main_from_str(buffer.baseAddress, UInt32(buffer.count), fd)
            }
        }
        thread.name = "hev-socks5-tunnel"
        thread.stackSize = 1 << 20
        thread.start()
        hevThread = thread
    }

    private func fail(_ message: String, _ completionHandler: @escaping (Error?) -> Void) {
        Shared.groupDefaults.set(message, forKey: Shared.lastErrorKey)
        completionHandler(NSError(domain: "GoodbyeDPI", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))
    }

    // MARK: - Network settings

    private static func networkSettings(for settings: TunnelSettings) -> NEPacketTunnelNetworkSettings {
        let net = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        net.mtu = NSNumber(value: mtu)

        let ipv4 = NEIPv4Settings(addresses: ["198.18.0.1"], subnetMasks: ["255.255.255.0"])
        ipv4.includedRoutes = [NEIPv4Route.default()]
        // Keep the local network (router, AirPlay, SSH to the phone) off the tunnel.
        ipv4.excludedRoutes = [
            NEIPv4Route(destinationAddress: "10.0.0.0", subnetMask: "255.0.0.0"),
            NEIPv4Route(destinationAddress: "172.16.0.0", subnetMask: "255.240.0.0"),
            NEIPv4Route(destinationAddress: "192.168.0.0", subnetMask: "255.255.0.0"),
            NEIPv4Route(destinationAddress: "169.254.0.0", subnetMask: "255.255.0.0"),
        ]
        net.ipv4Settings = ipv4

        let ipv6 = NEIPv6Settings(addresses: ["fd66:6f6f:6462::1"], networkPrefixLengths: [64])
        ipv6.includedRoutes = [NEIPv6Route.default()]
        net.ipv6Settings = ipv6

        let dns: NEDNSSettings
        if let url = settings.dns.dohURL {
            let doh = NEDNSOverHTTPSSettings(servers: settings.dns.servers)
            doh.serverURL = url
            dns = doh
        } else {
            dns = NEDNSSettings(servers: settings.dns.servers)
        }
        dns.matchDomains = [""]
        net.dnsSettings = dns
        return net
    }
}

/// byedpi's exit status, written by its thread and read by the start check.
private final class ExitBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Int?
    var value: Int? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
