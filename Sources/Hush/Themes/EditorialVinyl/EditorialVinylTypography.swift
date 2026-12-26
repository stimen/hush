import AppKit
import CoreText
import Foundation
import os
import SwiftUI

/// Three-role editorial grotesque and technical monospace font system for Editorial Vinyl Sleeve:
/// - **Barlow Condensed** (`Bold` / `SemiBold`) for display titles and section headlines.
/// - **Commissioner** (`SemiBold` / `Regular`) for track titles and liner notes.
/// - **Reddit Mono** (`Medium`) for catalog codes, DAC sample rates, and tabular indices.
public enum EditorialVinylFont {
    private struct FontAvailability: Sendable {
        var didAttemptRegistration: Bool = false
        var hasBarlowBold: Bool = false
        var hasBarlowSemiBold: Bool = false
        var hasCommissionerRegular: Bool = false
        var hasCommissionerSemiBold: Bool = false
        var hasCommissionerFamily: Bool = false
        var hasRedditMono: Bool = false
        var hasHiraginoSans: Bool = false
    }

    private static let fontFileNames: [String] = [
        "BarlowCondensed-Bold",
        "BarlowCondensed-SemiBold",
        "Commissioner",
        "RedditMono"
    ]

    private static let availabilityLock = OSAllocatedUnfairLock(initialState: FontAvailability())

    /// Registers bundled Editorial Vinyl Sleeve TTF fonts from `Bundle.module` (idempotent).
    @MainActor
    public static func registerFontsIfNeeded() {
        let alreadyRegistered = availabilityLock.withLock { $0.didAttemptRegistration }
        guard !alreadyRegistered else { return }

        registerBundledFontURLs()

        let availableFamilies = Set(NSFontManager.shared.availableFontFamilies)
        let probed = FontAvailability(
            didAttemptRegistration: true,
            hasBarlowBold: NSFont(name: "BarlowCondensed-Bold", size: 12) != nil,
            hasBarlowSemiBold: NSFont(name: "BarlowCondensed-SemiBold", size: 12) != nil,
            hasCommissionerRegular: NSFont(name: "Commissioner-Regular", size: 12) != nil,
            hasCommissionerSemiBold: NSFont(name: "Commissioner-SemiBold", size: 12) != nil,
            hasCommissionerFamily: availableFamilies.contains("Commissioner"),
            hasRedditMono: availableFamilies.contains("Reddit Mono")
                || NSFont(name: "RedditMono-Regular", size: 12) != nil,
            hasHiraginoSans: NSFont(name: "HiraginoSans-W4", size: 12) != nil
        )

        availabilityLock.withLock { state in
            state = probed
        }
    }

    // MARK: - Display & Headline (Barlow Condensed)

    public static func displayXL(size: CGFloat = 120) -> Font {
        let availability = resolvedAvailability()
        if availability.hasBarlowBold {
            return .custom("BarlowCondensed-Bold", size: size)
        }
        return .system(size: size, weight: .bold, design: .default).width(.condensed)
    }

    public static func displayLG(size: CGFloat = 64) -> Font {
        let availability = resolvedAvailability()
        if availability.hasBarlowBold {
            return .custom("BarlowCondensed-Bold", size: size)
        }
        return .system(size: size, weight: .bold, design: .default).width(.condensed)
    }

    public static func headlineLG(size: CGFloat = 36) -> Font {
        let availability = resolvedAvailability()
        if availability.hasBarlowSemiBold {
            return .custom("BarlowCondensed-SemiBold", size: size)
        }
        if availability.hasBarlowBold {
            return .custom("BarlowCondensed-Bold", size: size)
        }
        return .system(size: size, weight: .semibold, design: .default).width(.condensed)
    }

    public static func headlineMD(size: CGFloat = 24) -> Font {
        let availability = resolvedAvailability()
        if availability.hasBarlowSemiBold {
            return .custom("BarlowCondensed-SemiBold", size: size)
        }
        if availability.hasBarlowBold {
            return .custom("BarlowCondensed-Bold", size: size)
        }
        return .system(size: size, weight: .semibold, design: .default).width(.condensed)
    }

    // MARK: - Title & Body (Commissioner)

    public static func titleMD(size: CGFloat = 16) -> Font {
        let availability = resolvedAvailability()
        if availability.hasCommissionerSemiBold {
            return .custom("Commissioner-SemiBold", size: size)
        }
        if availability.hasCommissionerFamily {
            return .custom("Commissioner", size: size).weight(.semibold)
        }
        return .system(size: size, weight: .semibold, design: .default)
    }

    public static func bodyLG(size: CGFloat = 16) -> Font {
        let availability = resolvedAvailability()
        if availability.hasCommissionerRegular {
            return .custom("Commissioner-Regular", size: size)
        }
        if availability.hasCommissionerFamily {
            return .custom("Commissioner", size: size).weight(.regular)
        }
        return .system(size: size, weight: .regular, design: .default)
    }

    public static func bodyMD(size: CGFloat = 14) -> Font {
        let availability = resolvedAvailability()
        if availability.hasCommissionerRegular {
            return .custom("Commissioner-Regular", size: size)
        }
        if availability.hasCommissionerFamily {
            return .custom("Commissioner", size: size).weight(.regular)
        }
        return .system(size: size, weight: .regular, design: .default)
    }

    // MARK: - Technical Monospace Labels (Reddit Mono)

    public static func labelLG(size: CGFloat = 13) -> Font {
        let availability = resolvedAvailability()
        if availability.hasRedditMono {
            return .custom("Reddit Mono", size: size).weight(.medium).monospacedDigit()
        }
        return .system(size: size, weight: .medium, design: .monospaced).monospacedDigit()
    }

    public static func labelMD(size: CGFloat = 12) -> Font {
        let availability = resolvedAvailability()
        if availability.hasRedditMono {
            return .custom("Reddit Mono", size: size).weight(.medium).monospacedDigit()
        }
        return .system(size: size, weight: .medium, design: .monospaced).monospacedDigit()
    }

    public static func labelSM(size: CGFloat = 12) -> Font {
        let availability = resolvedAvailability()
        if availability.hasRedditMono {
            return .custom("Reddit Mono", size: size).weight(.medium).monospacedDigit()
        }
        return .system(size: size, weight: .medium, design: .monospaced).monospacedDigit()
    }

    // MARK: - Japanese Editorial Obi Label

    public static func japaneseLabel(size: CGFloat = 12) -> Font {
        let availability = resolvedAvailability()
        if availability.hasHiraginoSans {
            return .custom("HiraginoSans-W4", size: size)
        }
        return .system(size: size, weight: .regular, design: .default)
    }

    // MARK: - Private Registration & Thread-Safe Probing

    private static func resolvedAvailability() -> FontAvailability {
        availabilityLock.withLock { state in
            if state.didAttemptRegistration {
                return state
            }
            registerBundledFontURLs()
            let probed = FontAvailability(
                didAttemptRegistration: true,
                hasBarlowBold: coreTextFontExists(postScriptName: "BarlowCondensed-Bold"),
                hasBarlowSemiBold: coreTextFontExists(postScriptName: "BarlowCondensed-SemiBold"),
                hasCommissionerRegular: coreTextFontExists(postScriptName: "Commissioner-Regular"),
                hasCommissionerSemiBold: coreTextFontExists(postScriptName: "Commissioner-SemiBold"),
                hasCommissionerFamily: coreTextFamilyExists("Commissioner"),
                hasRedditMono: coreTextFamilyExists("Reddit Mono")
                    || coreTextFontExists(postScriptName: "RedditMono-Regular"),
                hasHiraginoSans: coreTextFontExists(postScriptName: "HiraginoSans-W4")
            )
            state = probed
            return probed
        }
    }

    private static func registerBundledFontURLs() {
        var registeredURLs = Set<URL>()

        for name in fontFileNames {
            let candidates: [URL?] = [
                Bundle.module.url(forResource: name, withExtension: "ttf"),
                Bundle.module.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts")
            ]
            for url in candidates.compactMap({ $0 }) where registeredURLs.insert(url).inserted {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }

        if registeredURLs.isEmpty,
           let allTTFs = Bundle.module.urls(forResourcesWithExtension: "ttf", subdirectory: nil)
        {
            for url in allTTFs where registeredURLs.insert(url).inserted {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    private static func coreTextFontExists(postScriptName: String) -> Bool {
        let attributes: [CFString: Any] = [kCTFontNameAttribute: postScriptName]
        let descriptor = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
        let matches = CTFontDescriptorCreateMatchingFontDescriptors(descriptor, nil) as? [CTFontDescriptor]
        return matches?.isEmpty == false
    }

    private static func coreTextFamilyExists(_ familyName: String) -> Bool {
        let attributes: [CFString: Any] = [kCTFontFamilyNameAttribute: familyName]
        let descriptor = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
        let matches = CTFontDescriptorCreateMatchingFontDescriptors(descriptor, nil) as? [CTFontDescriptor]
        return matches?.isEmpty == false
    }
}

/// Named Editorial Vinyl Sleeve text styles matching `DESIGN.md` typography scale, letter-spacing, and tabular digits.
public enum EditorialVinylTextStyle: Sendable {
    case displayXL
    case displayLG
    case headlineLG
    case headlineMD
    case titleMD
    case bodyLG
    case bodyMD
    case labelLG
    case labelMD
    case labelSM
    case japaneseLabel

    public var font: Font {
        switch self {
        case .displayXL: return EditorialVinylFont.displayXL()
        case .displayLG: return EditorialVinylFont.displayLG()
        case .headlineLG: return EditorialVinylFont.headlineLG()
        case .headlineMD: return EditorialVinylFont.headlineMD()
        case .titleMD: return EditorialVinylFont.titleMD()
        case .bodyLG: return EditorialVinylFont.bodyLG()
        case .bodyMD: return EditorialVinylFont.bodyMD()
        case .labelLG: return EditorialVinylFont.labelLG()
        case .labelMD: return EditorialVinylFont.labelMD()
        case .labelSM: return EditorialVinylFont.labelSM()
        case .japaneseLabel: return EditorialVinylFont.japaneseLabel()
        }
    }

    public var tracking: CGFloat {
        switch self {
        case .displayXL: return -2.0
        case .displayLG: return -1.0
        case .headlineLG: return -0.5
        case .headlineMD: return 0.0
        case .titleMD: return 0.0
        case .bodyLG: return 0.0
        case .bodyMD: return 0.0
        case .labelLG: return 0.5
        case .labelMD: return 0.8
        case .labelSM: return 1.0
        case .japaneseLabel: return 1.0
        }
    }

    public var lineSpacing: CGFloat {
        switch self {
        case .displayXL, .displayLG: return 0
        case .headlineLG, .headlineMD: return 2
        case .titleMD, .bodyLG: return 4
        case .bodyMD: return 3
        case .labelLG, .labelMD, .labelSM, .japaneseLabel: return 1
        }
    }

    public var usesTabularDigits: Bool {
        switch self {
        case .labelLG, .labelMD, .labelSM:
            return true
        case .displayXL, .displayLG, .headlineLG, .headlineMD, .titleMD, .bodyLG, .bodyMD, .japaneseLabel:
            return false
        }
    }
}

private struct EditorialVinylTextStyleModifier: ViewModifier {
    let style: EditorialVinylTextStyle

    func body(content: Content) -> some View {
        if style.usesTabularDigits {
            content
                .font(style.font)
                .tracking(style.tracking)
                .lineSpacing(style.lineSpacing)
                .monospacedDigit()
        } else {
            content
                .font(style.font)
                .tracking(style.tracking)
                .lineSpacing(style.lineSpacing)
        }
    }
}

public extension View {
    func editorialTextStyle(_ style: EditorialVinylTextStyle) -> some View {
        modifier(EditorialVinylTextStyleModifier(style: style))
    }

    func editorialDisplayXL() -> some View { editorialTextStyle(.displayXL) }
    func editorialDisplayLG() -> some View { editorialTextStyle(.displayLG) }
    func editorialHeadlineLG() -> some View { editorialTextStyle(.headlineLG) }
    func editorialHeadlineMD() -> some View { editorialTextStyle(.headlineMD) }
    func editorialTitleMD() -> some View { editorialTextStyle(.titleMD) }
    func editorialBodyLG() -> some View { editorialTextStyle(.bodyLG) }
    func editorialBodyMD() -> some View { editorialTextStyle(.bodyMD) }
    func editorialLabelLG() -> some View { editorialTextStyle(.labelLG) }
    func editorialLabelMD() -> some View { editorialTextStyle(.labelMD) }
    func editorialLabelSM() -> some View { editorialTextStyle(.labelSM) }
    func editorialJapaneseLabel() -> some View { editorialTextStyle(.japaneseLabel) }
}
