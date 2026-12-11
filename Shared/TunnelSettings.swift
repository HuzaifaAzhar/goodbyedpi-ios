import Foundation

/// Everything the tunnel needs, passed from the app in `providerConfiguration`.
struct TunnelSettings: Codable, Equatable {
    /// byedpi desync arguments, e.g. "--split 2". Listen address and port are added by the tunnel.
    var arguments: String = Strategy.split2.arguments
    var dns: DNSChoice = .cloudflare
    /// Refuse UDP so QUIC falls back to TCP (GoodbyeDPI's -q, part of -9). Breaks calls and games while on.
    var blockUDP: Bool = true
    /// Send decoy requests first (GoodbyeDPI's --wrong-chksum and --wrong-seq, part of -9). See FakePackets.h.
    var fakePackets: Bool = false

    static let providerKey = "settings"

    func providerConfiguration() -> [String: Any] {
        let data = (try? JSONEncoder().encode(self)) ?? Data()
        return [Self.providerKey: data]
    }

    init() {}

    init?(providerConfiguration: [String: Any]?) {
        guard let data = providerConfiguration?[Self.providerKey] as? Data,
              let decoded = try? JSONDecoder().decode(TunnelSettings.self, from: data) else { return nil }
        self = decoded
    }

    /// Settings saved by an older version lack the newer fields; those keep their defaults.
    init(from decoder: Decoder) throws {
        self.init()
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        arguments = try saved.decodeIfPresent(String.self, forKey: .arguments) ?? arguments
        dns = try saved.decodeIfPresent(DNSChoice.self, forKey: .dns) ?? dns
        blockUDP = try saved.decodeIfPresent(Bool.self, forKey: .blockUDP) ?? blockUDP
        fakePackets = try saved.decodeIfPresent(Bool.self, forKey: .fakePackets) ?? fakePackets
    }

    private enum CodingKeys: String, CodingKey {
        case arguments, dns, blockUDP, fakePackets
    }
}

/// byedpi presets. Only socket-level methods: byedpi's own fake-packet options don't exist on Apple platforms,
/// so `TunnelSettings.fakePackets` adds them separately and works with any of these.
enum Strategy: String, CaseIterable, Identifiable, Codable {
    case split2, disorder2, split1, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .split2: "Split at byte 2"
        case .disorder2: "Split at byte 2, reversed"
        case .split1: "Split at byte 1"
        case .custom: "Custom"
        }
    }

    var detail: String {
        switch self {
        case .split2: "Closest to Windows -9 that works here. Start here."
        case .disorder2: "Like -9's reverse order. Less reliable on PTCL."
        case .split1: "Same idea, smaller first piece."
        case .custom: "Your own byedpi arguments."
        }
    }

    var arguments: String {
        switch self {
        case .split2: "--split 2"
        case .disorder2: "--disorder 2"
        case .split1: "--split 1"
        case .custom: ""
        }
    }

    static func matching(_ arguments: String) -> Strategy {
        let normalized = arguments.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return allCases.first { $0 != .custom && $0.arguments == normalized } ?? .custom
    }
}

enum DNSChoice: String, CaseIterable, Identifiable, Codable {
    case cloudflare, google, quad9, plain

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cloudflare: "Cloudflare"
        case .google: "Google"
        case .quad9: "Quad9"
        case .plain: "Plain DNS"
        }
    }

    var detail: String {
        switch self {
        case .cloudflare, .google, .quad9: "Encrypted (DNS over HTTPS)"
        case .plain: "1.1.1.1, unencrypted. Your ISP can still block names."
        }
    }

    /// nil for plain DNS.
    var dohURL: URL? {
        switch self {
        case .cloudflare: URL(string: "https://cloudflare-dns.com/dns-query")
        case .google: URL(string: "https://dns.google/dns-query")
        case .quad9: URL(string: "https://dns.quad9.net/dns-query")
        case .plain: nil
        }
    }

    var servers: [String] {
        switch self {
        case .cloudflare, .plain: ["1.1.1.1", "1.0.0.1"]
        case .google: ["8.8.8.8", "8.8.4.4"]
        case .quad9: ["9.9.9.9", "149.112.112.112"]
        }
    }
}

enum Shared {
    static var appGroup: String {
        Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String ?? "group.com.huzaifa.goodbyedpi"
    }

    static var groupDefaults: UserDefaults { UserDefaults(suiteName: appGroup) ?? .standard }

    /// Set by the tunnel when it fails to start, read by the app.
    static let lastErrorKey = "lastTunnelError"

    /// Message the app sends to read the tunnel's state. The reply is little-endian UInt64s: packets and bytes to
    /// apps, packets and bytes from apps, then the fake packet state, count and errno (see FakePackets.h).
    static let statsMessage = Data("stats".utf8)

    /// Where the tunnel waits for the raw sockets that fake packets need.
    static var rawSocketPath: String? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("raw.sock").path
    }

    /// Splits a command line into words, honouring "double" and 'single' quotes.
    static func splitArguments(_ line: String) -> [String] {
        var words: [String] = []
        var current = ""
        var quote: Character?
        var hasWord = false
        for ch in line {
            if let q = quote {
                if ch == q { quote = nil } else { current.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch
                hasWord = true
            } else if ch.isWhitespace {
                if hasWord { words.append(current); current = ""; hasWord = false }
            } else {
                current.append(ch)
                hasWord = true
            }
        }
        if hasWord { words.append(current) }
        return words
    }
}
