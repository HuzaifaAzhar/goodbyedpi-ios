import NetworkExtension
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var tunnel: TunnelController
    @State private var customMode = false
    @FocusState private var editingArgs: Bool

    private var phase: PacketStrip.Phase {
        switch tunnel.status {
        case .connected: .on
        case .connecting, .disconnecting, .reasserting: .busy
        default: .off
        }
    }

    private var stateWord: String {
        switch tunnel.status {
        case .connected: "On"
        case .connecting, .reasserting: "Starting"
        case .disconnecting: "Stopping"
        default: "Off"
        }
    }

    private var stateTint: Color {
        switch phase {
        case .on: Theme.pine
        case .busy: Theme.amber
        case .off: Theme.slate
        }
    }

    private var selectedStrategy: Strategy {
        customMode ? .custom : Strategy.matching(tunnel.settings.arguments)
    }

    var body: some View {
        List {
            hero
            if let error = tunnel.errorMessage { errorSection(error) }
            if tunnel.needsReconnect { reconnectSection }
            if tunnel.isOn { trafficSection }
            strategySection
            fakeSection
            dnsSection
            udpSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .onAppear { customMode = Strategy.matching(tunnel.settings.arguments) == .custom }
    }

    // MARK: - Hero

    private var hero: some View {
        Section {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(stateWord)
                        .font(.system(size: 60, weight: .heavy).width(.expanded))
                        .foregroundStyle(stateTint)
                        .contentTransition(.opacity)
                        .animation(.easeOut(duration: 0.2), value: stateWord)
                    Text(heroCaption)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    editingArgs = false
                    tunnel.toggle()
                } label: {
                    PacketStrip(phase: phase, cut: splitPosition, reorder: isReorder)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .sensoryFeedback(.impact(weight: .medium), trigger: tunnel.status == .connected)
                .accessibilityLabel(tunnel.isOn ? "Turn off GoodbyeDPI" : "Turn on GoodbyeDPI")

                Text(tunnel.isOn || tunnel.isBusy ? "Tap the packet to turn off." : "Tap the packet to turn on.")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
            .padding(.top, 28)
            .padding(.bottom, 8)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
        }
    }

    private var heroCaption: String {
        switch phase {
        case .on:
            if isReorder {
                return "New connections are split after byte \(splitPosition) and the pieces are sent out of order, so the filter can't read the site name."
            }
            return "New connections are split after byte \(splitPosition), so the filter can't read the site name."
        case .busy:
            return tunnel.status == .disconnecting ? "Closing the tunnel." : "Starting the tunnel on this iPhone."
        case .off:
            return "Sites load the way your ISP allows."
        }
    }

    /// First number after a split-type flag, for the drawing only. byedpi does the real parsing.
    private var splitPosition: Int {
        let words = Shared.splitArguments(tunnel.settings.arguments)
        let flags: Set<String> = ["-s", "--split", "-d", "--disorder", "-o", "--oob", "-q", "--disoob"]
        for (i, word) in words.enumerated() where flags.contains(word) && i + 1 < words.count {
            let digits = words[i + 1].prefix { $0.isNumber }
            if let n = Int(digits), n > 0 { return n }
        }
        return 2
    }

    private var isReorder: Bool {
        let words = Set(Shared.splitArguments(tunnel.settings.arguments))
        return !words.isDisjoint(with: ["-d", "--disorder", "-q", "--disoob"])
    }

    // MARK: - Messages

    private func errorSection(_ message: String) -> some View {
        Section {
            Label {
                Text(message).font(.subheadline)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
            }
        }
    }

    private var reconnectSection: some View {
        Section {
            Button {
                tunnel.reconnect()
            } label: {
                Label("Reconnect to use the new settings", systemImage: "arrow.triangle.2.circlepath")
            }
        }
    }

    // MARK: - Traffic

    private var trafficSection: some View {
        Section("Traffic") {
            LabeledContent("Downloaded", value: Self.bytes(tunnel.received))
            LabeledContent("Uploaded", value: Self.bytes(tunnel.sent))
            if let fakes = tunnel.fakeStatus {
                LabeledContent("Fake packets", value: fakes)
            }
            if let since = tunnel.connectedSince {
                LabeledContent("On for") {
                    Text(since, style: .timer).monospacedDigit()
                }
            }
        }
    }

    private static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .file)
    }

    // MARK: - Strategy

    private var strategySection: some View {
        Section {
            ForEach(Strategy.allCases) { strategy in
                Button {
                    if strategy == .custom {
                        customMode = true
                        editingArgs = true
                    } else {
                        customMode = false
                        editingArgs = false
                        tunnel.settings.arguments = strategy.arguments
                    }
                } label: {
                    choiceRow(title: strategy.title, detail: strategy.detail, selected: selectedStrategy == strategy)
                }
                .buttonStyle(.plain)
            }
            if selectedStrategy == .custom {
                TextField("--split 2", text: $tunnel.settings.arguments, axis: .vertical)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($editingArgs)
                    .submitLabel(.done)
            }
        } header: {
            Text("How to split")
        } footer: {
            Text("Runs byedpi with: \(tunnel.settings.arguments.isEmpty ? "(nothing yet)" : tunnel.settings.arguments)")
        }
    }

    private var fakeSection: some View {
        Section {
            Toggle("Fake packets", isOn: $tunnel.settings.fakePackets)
                .tint(Theme.pine)
        } footer: {
            Text("Like --wrong-chksum and --wrong-seq in Windows -9: a decoy request for wikipedia.org goes out first, and only the filter takes it seriously. If you turn the VPN on from Settings, open this app once to start them.")
        }
    }

    // MARK: - DNS

    private var dnsSection: some View {
        Section {
            ForEach(DNSChoice.allCases) { choice in
                Button {
                    tunnel.settings.dns = choice
                } label: {
                    choiceRow(title: choice.title, detail: choice.detail, selected: tunnel.settings.dns == choice)
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("Look up sites with")
        } footer: {
            Text("Some sites are blocked by name lookup rather than by inspection. Encrypted DNS gets past that.")
        }
    }

    private var udpSection: some View {
        Section {
            Toggle("Block QUIC", isOn: $tunnel.settings.blockUDP)
                .tint(Theme.pine)
        } footer: {
            Text("On by default, like -q in Windows -9: apps fall back to HTTPS over TCP, which can be split. Calls and games that need UDP won't work while this is on.")
        }
    }

    private func choiceRow(title: String, detail: String, selected: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: "checkmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.pine)
                .opacity(selected ? 1 : 0)
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
