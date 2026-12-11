import SwiftUI
import UIKit

enum Theme {
    /// Connected. Green because it means "working", nothing more.
    static let pine = Color(light: 0x12805C, dark: 0x3CC48F)
    /// Starting or stopping.
    static let amber = Color(light: 0xB87A0F, dark: 0xE0A93A)
    /// Off.
    static let slate = Color(light: 0x5E6B78, dark: 0x93A1AE)
    static let background = Color(light: 0xE9EDF0, dark: 0x11171D)
    static let warning = Color(light: 0xB3261E, dark: 0xFF8A80)
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}
