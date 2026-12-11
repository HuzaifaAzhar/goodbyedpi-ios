import SwiftUI

/// The connect control: the first bytes of a TLS ClientHello, which is what GoodbyeDPI cuts.
/// Off, the bytes sit in one piece. On, they come apart at the split position the strategy uses.
struct PacketStrip: View {
    enum Phase { case off, busy, on }

    let phase: Phase
    /// Bytes in the first piece.
    let cut: Int
    /// "Disorder" strategies send the second piece first; the first piece drops below the line.
    let reorder: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    // 16 03 01 = TLS handshake record; 02 00 = length; 01 = ClientHello; 03 03 = TLS 1.2 field.
    private static let bytes = ["16", "03", "01", "02", "00", "01", "00", "01", "fc", "03", "03"]

    private var tint: Color {
        switch phase {
        case .off: Theme.slate
        case .busy: Theme.amber
        case .on: Theme.pine
        }
    }

    private var gap: CGFloat {
        switch phase {
        case .off: 3
        case .busy: pulse ? 16 : 6
        case .on: 22
        }
    }

    var body: some View {
        GeometryReader { geo in
            let count = CGFloat(Self.bytes.count + 1)  // + the trailing ellipsis cell
            let spacing: CGFloat = 3
            let cell = max(18, (geo.size.width - 22 - spacing * (count - 2)) / count)
            let split = min(max(cut, 1), Self.bytes.count - 1)

            HStack(alignment: .center, spacing: gap) {
                piece(Array(Self.bytes[..<split]), cell: cell, spacing: spacing, lead: true)
                    .offset(y: phase == .on && reorder ? 10 : 0)
                piece(Array(Self.bytes[split...]) + ["…"], cell: cell, spacing: spacing, lead: false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: 64)
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.62), value: phase)
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.62), value: cut)
        .onChange(of: phase, initial: true) { _, newPhase in
            guard newPhase == .busy, !reduceMotion else { pulse = false; return }
            withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { pulse = true }
        }
    }

    private func piece(_ bytes: [String], cell: CGFloat, spacing: CGFloat, lead: Bool) -> some View {
        HStack(spacing: spacing) {
            ForEach(Array(bytes.enumerated()), id: \.offset) { _, byte in
                Text(byte)
                    .font(.system(size: cell * 0.46, weight: .semibold, design: .monospaced))
                    .foregroundStyle(lead && phase != .off ? Color.white : tint)
                    .frame(width: cell, height: cell * 1.5)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(lead && phase != .off ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(0.14)))
                    )
            }
        }
    }
}
