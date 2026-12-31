import Foundation

/// Colour override for an icon element (the outer ring's top marker or the
/// middle icon/text).
///
/// - `.automatic`: keeps the source's own default colouring rule (e.g. metric
///   colour for volume, Bluetooth icon colour for Bluetooth audio, pressure
///   level colour for memory pressure).
/// - `.primary`: forces the menu bar's adaptive foreground ink (black on light
///   menu bars, white on dark ones) so the element stays monochrome and system-
///   tintable as a template region.
/// - `.custom`: tints the element with an explicit colour from the preset
///   palette or system colour picker.
enum IconElementColorSelection: Equatable, Hashable, Sendable {
    case automatic
    case primary
    case custom(IconRGBA)

    static let `default`: IconElementColorSelection = .automatic

    var isAutomatic: Bool {
        if case .automatic = self { return true }
        return false
    }

    var customColor: IconRGBA? {
        if case let .custom(color) = self { return color }
        return nil
    }

    func resolvedRole(over defaultRole: IconColorRole) -> IconColorRole {
        switch self {
        case .automatic:
            return defaultRole
        case .primary:
            return .primary
        case let .custom(rgba):
            if rgba.isPrimaryAdaptive { return .primary }
            return .custom(rgba.normalized())
        }
    }
}

extension IconElementColorSelection {
    var storageValue: String {
        switch self {
        case .automatic:
            "automatic"
        case .primary:
            "primary"
        case let .custom(color):
            "custom:\(color.red),\(color.green),\(color.blue),\(color.alpha)"
        }
    }

    init(storageValue: String) {
        if storageValue == "automatic" {
            self = .automatic
            return
        }
        if storageValue == "primary" {
            self = .primary
            return
        }
        if storageValue.hasPrefix("custom:") {
            let parts = storageValue.dropFirst("custom:".count).split(separator: ",")
            if parts.count == 4,
               let red = Double(parts[0]), let green = Double(parts[1]),
               let blue = Double(parts[2]), let alpha = Double(parts[3]),
               [red, green, blue, alpha].allSatisfy({ $0.isFinite && (0...1).contains($0) }) {
                let rgba = IconRGBA(red: red, green: green, blue: blue, alpha: alpha)
                self = rgba.isPrimaryAdaptive ? .primary : .custom(rgba)
                return
            }
        }
        self = .default
    }
}

extension IconElementColorSelection: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(storageValue: try container.decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storageValue)
    }
}

/// Colour / visibility override for an icon's unfilled background tracks
/// (outer-ring groove and inactive bottom-indicator dots/arc).
///
/// - `.automatic`: keeps the default 22% adaptive menu-bar foreground ink
///   (`.inactive`), staying monochrome and template-tintable.
/// - `.hidden`: hides unfilled tracks completely (transparent) for a minimal look.
/// - `.custom`: draws the track with a tinted colour at subtle track opacity.
enum IconTrackColorSelection: Equatable, Hashable, Sendable {
    case automatic
    case hidden
    case custom(IconRGBA)

    static let `default`: IconTrackColorSelection = .automatic
    static let customTrackOpacity: Double = 0.35

    var isAutomatic: Bool {
        if case .automatic = self { return true }
        return false
    }

    func resolvedRole(over defaultRole: IconColorRole) -> IconColorRole {
        switch self {
        case .automatic:
            return defaultRole
        case .hidden:
            return .custom(IconRGBA(red: 0, green: 0, blue: 0, alpha: 0))
        case let .custom(raw):
            let c = raw.normalized()
            if c.isPrimaryAdaptive { return defaultRole }
            return .custom(IconRGBA(
                red: c.red,
                green: c.green,
                blue: c.blue,
                alpha: c.alpha * Self.customTrackOpacity
            ))
        }
    }
}

extension IconTrackColorSelection {
    var storageValue: String {
        switch self {
        case .automatic:
            "automatic"
        case .hidden:
            "hidden"
        case let .custom(color):
            "custom:\(color.red),\(color.green),\(color.blue),\(color.alpha)"
        }
    }

    init(storageValue: String) {
        if storageValue == "automatic" {
            self = .automatic
            return
        }
        if storageValue == "hidden" {
            self = .hidden
            return
        }
        if storageValue.hasPrefix("custom:") {
            let parts = storageValue.dropFirst("custom:".count).split(separator: ",")
            if parts.count == 4,
               let red = Double(parts[0]), let green = Double(parts[1]),
               let blue = Double(parts[2]), let alpha = Double(parts[3]),
               [red, green, blue, alpha].allSatisfy({ $0.isFinite && (0...1).contains($0) }) {
                let rgba = IconRGBA(red: red, green: green, blue: blue, alpha: alpha)
                self = rgba.isPrimaryAdaptive ? .automatic : .custom(rgba)
                return
            }
        }
        self = .default
    }
}

extension IconTrackColorSelection: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(storageValue: try container.decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storageValue)
    }
}

/// Font weight override for numeric/text readouts inside a ring icon (both the
/// top gap value and the middle text slot). `.automatic` preserves the historical
/// rounded `.bold` weight so existing icons do not change.
enum IconTextWeightOption: String, CaseIterable, Identifiable, Codable, Equatable, Hashable, Sendable {
    case automatic
    case regular
    case medium
    case semibold
    case bold

    var id: Self { self }

    static let `default`: IconTextWeightOption = .automatic
}
