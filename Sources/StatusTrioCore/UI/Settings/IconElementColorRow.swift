import SwiftUI

/// Shared colour row for per-icon top-marker and middle-content overrides.
///
/// Offers Automatic (keep the source's own colour rule), Primary (menu-bar
/// adaptive ink), the shared preset palette, a custom colour picker, and reset.
struct IconElementColorRow: View {
    let titleKey: LocalizationKey
    let subtitleKey: LocalizationKey
    var symbol: String = "paintpalette.fill"
    var tint: Color = .purple
    @Binding var selection: IconElementColorSelection
    @EnvironmentObject private var localization: Localization

    var body: some View {
        SettingsRow(
            symbol,
            tint: tint,
            title: localization.string(titleKey),
            subtitle: localization.string(subtitleKey),
            subtitlePlacement: .bottom
        ) {
            HStack(spacing: 6) {
                Button {
                    selection = .automatic
                } label: {
                    AutomaticColorSwatch(isSelected: selection == .automatic)
                }
                .buttonStyle(.plain)
                .help(localization.string(.settingsColorsAutomatic))
                .accessibilityLabel(localization.string(.settingsColorsAutomatic))
                .accessibilityAddTraits(selection == .automatic ? [.isSelected] : [])

                PaletteColorControl(
                    selection: proxyBinding,
                    defaultColor: .white,
                    showsDefaultSwatch: false,
                    showsPrimary: true,
                    primarySelected: selection == .primary,
                    onPrimary: { selection = .primary },
                    onReset: { selection = .automatic },
                    resetDisabled: selection == .automatic,
                    presetSelected: { selection == .custom($0) }
                )
            }
        }
    }

    private var proxyBinding: Binding<IconRGBA> {
        Binding(
            get: {
                switch selection {
                case .automatic, .primary:
                    return .primaryAdaptive
                case let .custom(color):
                    return color
                }
            },
            set: { rgba in
                selection = rgba.isPrimaryAdaptive ? .primary : .custom(rgba.normalized())
            }
        )
    }
}

/// Shared colour / visibility row for an icon's unfilled background tracks
/// (outer-ring groove and inactive bottom-indicator dots/arc).
struct IconTrackColorRow: View {
    let titleKey: LocalizationKey
    let subtitleKey: LocalizationKey
    @Binding var selection: IconTrackColorSelection
    @EnvironmentObject private var localization: Localization

    var body: some View {
        SettingsRow(
            "circle.dashed",
            tint: .indigo,
            title: localization.string(titleKey),
            subtitle: localization.string(subtitleKey),
            subtitlePlacement: .bottom
        ) {
            HStack(spacing: 6) {
                Button {
                    selection = .automatic
                } label: {
                    AutomaticColorSwatch(isSelected: selection == .automatic)
                }
                .buttonStyle(.plain)
                .help(localization.string(.settingsColorsAutomatic))
                .accessibilityLabel(localization.string(.settingsColorsAutomatic))
                .accessibilityAddTraits(selection == .automatic ? [.isSelected] : [])

                Button {
                    selection = .hidden
                } label: {
                    HiddenTrackSwatch(isSelected: selection == .hidden)
                }
                .buttonStyle(.plain)
                .help(localization.string(.settingsColorsHidden))
                .accessibilityLabel(localization.string(.settingsColorsHidden))
                .accessibilityAddTraits(selection == .hidden ? [.isSelected] : [])

                PaletteColorControl(
                    selection: proxyBinding,
                    defaultColor: .white,
                    showsDefaultSwatch: false,
                    showsPrimary: false,
                    onReset: { selection = .automatic },
                    resetDisabled: selection == .automatic,
                    presetSelected: { selection == .custom($0) }
                )
            }
        }
    }

    private var proxyBinding: Binding<IconRGBA> {
        Binding(
            get: {
                switch selection {
                case .automatic, .hidden:
                    return .primaryAdaptive
                case let .custom(color):
                    return color
                }
            },
            set: { rgba in
                selection = rgba.isPrimaryAdaptive ? .automatic : .custom(rgba.normalized())
            }
        )
    }
}

/// Compact circular swatch for the `.hidden` track choice, matching the exact
/// 16x16 geometry and selection ring of `AutomaticColorSwatch`.
private struct HiddenTrackSwatch: View {
    let isSelected: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.secondary.opacity(0.14))
            Image(systemName: "eye.slash")
                .font(.system(size: 7.5, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .frame(width: 16, height: 16)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
        .overlay(
            Circle().strokeBorder(
                isSelected ? Color.accentColor : Color.secondary.opacity(0.3),
                lineWidth: isSelected ? 2 : 1
            )
        )
        .padding(3)
        .contentShape(Circle())
    }
}

/// Compact circular swatch for the `.automatic` choice, matching the exact
/// 16x16 geometry and selection ring of `AdaptiveInkSwatch` and the preset dots
/// so narrow 3-column instance editor rows never compress or clip it.
private struct AutomaticColorSwatch: View {
    let isSelected: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    AngularGradient(
                        colors: [
                            Color(red: 0.30, green: 0.78, blue: 0.50),
                            Color(red: 0.29, green: 0.56, blue: 1.00),
                            Color(red: 0.64, green: 0.47, blue: 0.96),
                            Color(red: 0.96, green: 0.65, blue: 0.14),
                            Color(red: 0.30, green: 0.78, blue: 0.50),
                        ],
                        center: .center
                    )
                )
            Circle()
                .fill(.background.opacity(0.68))
                .padding(3.5)
            Image(systemName: "sparkles")
                .font(.system(size: 7.5, weight: .bold))
                .foregroundStyle(.primary)
        }
        .frame(width: 16, height: 16)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
        .overlay(
            Circle().strokeBorder(
                isSelected ? Color.accentColor : Color.secondary.opacity(0.3),
                lineWidth: isSelected ? 2 : 1
            )
        )
        .padding(3)
        .contentShape(Circle())
    }
}
