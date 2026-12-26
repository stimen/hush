import Foundation
import SwiftUI

/// Appearance mode within the Editorial Vinyl interface theme.
/// Switching appearance keeps the `EditorialVinylShellView` tree alive with zero state loss.
public enum EditorialAppearance: String, CaseIterable, Identifiable, Codable, Sendable {
    case light
    case dark
    case system

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .light:
            return "Light"
        case .dark:
            return "Dark"
        case .system:
            return "System"
        }
    }

    public var preferredColorScheme: ColorScheme? {
        switch self {
        case .light:
            return .light
        case .dark:
            return .dark
        case .system:
            return nil
        }
    }

    public func isDark(for systemColorScheme: ColorScheme) -> Bool {
        switch self {
        case .light:
            return false
        case .dark:
            return true
        case .system:
            return systemColorScheme == .dark
        }
    }
}
