import Foundation

enum IconPaletteResolver {
    static func resolve(role: IconColorRole, style: SlotColorStyle) -> IconColorRole {
        let semanticRole = role.semanticRole
        switch style {
        case .automatic:
            return role
        case let .fixed(rawColor):
            let color = rawColor.normalized()
            guard semanticRole == .inactive else { return .custom(color) }
            return .custom(IconRGBA(
                red: color.red,
                green: color.green,
                blue: color.blue,
                alpha: color.alpha * IconColorRole.inactiveTrackOpacity
            ))
        case let .semanticOverrides(colors):
            guard let semanticRole else { return role }
            if let color = colors[semanticRole] { return .custom(color.normalized()) }
            // #389: `connected` now has its own semantic role. An older override
            // that only coloured `powered` (before the split) keeps covering the
            // connected state, so an existing configuration never changes look.
            if semanticRole == .connected, let color = colors[.powered] {
                return .custom(color.normalized())
            }
            return role
        }
    }

    static func apply(
        _ scene: IconSceneState,
        appearance: IconAppearanceConfiguration,
        centerSource: CenterSource? = nil
    ) -> IconSceneState {
        let outerRing = scene.outerRing.map { ring in
            OuterRingState(
                segments: ring.segments.map {
                    RingSegmentState(progress: $0.progress, color: resolve(role: $0.color, style: appearance.outerRing.color), position: $0.position)
                },
                gap: ring.gap,
                layout: ring.layout,
                isPartial: ring.isPartial,
                accessory: ring.accessory.map { accessory in
                    switch accessory {
                    case let .symbol(symbol):
                        let base = resolve(role: symbol.color, style: appearance.outerRing.color)
                        return .symbol(IconSymbolState(
                            source: symbol.source,
                            color: appearance.topMarkerColor.resolvedRole(over: base),
                            scale: symbol.scale
                        ))
                    case let .text(text):
                        let base = resolve(role: text.color, style: appearance.outerRing.color)
                        return .text(IconTextState(
                            text: text.text,
                            color: appearance.topMarkerColor.resolvedRole(over: base),
                            scale: text.scale
                        ))
                    }
                },
                effect: ring.effect,
                strokeScale: appearance.outerRing.strokeScale,
                inactiveColor: appearance.trackColor.resolvedRole(
                    over: resolve(role: ring.inactiveColor, style: appearance.outerRing.color)
                ),
                // Appearance resolution must not reset the #205 gap-progress mode
                // or the ring outline.
                gapProgressMode: ring.gapProgressMode,
                shape: ring.shape
            )
        }
        // Network/input/text centres are drawn from the neutral legacy scale, so
        // the appearance factor (Wi-Fi centre size) is applied here. Bluetooth
        // centres already carry their own absolute symbol scale, so applying the
        // factor again double-scaled them — skip it for those sources.
        let bluetoothCentre = centerSource == .bluetoothAudioOutput
            || centerSource == .connectedBluetoothDevice
            || centerSource == .pinnedBluetoothGlyph
        let centerScaleFactor = bluetoothCentre
            ? 1.0
            : appearance.center.symbolScale / CenterAppearance.classic.symbolScale
        let effectiveCenterScale = appearance.center.effectiveSymbolScale
        let normalizedPercentageScale = appearance.center.normalizedPercentageScale
        let normalizedSizePercentage = appearance.center.normalizedSizePercentage
        let center: CenterState? = scene.center.map { state in
            switch state {
            case let .symbol(symbol):
                let normalizedScale = centerSource == .network
                    ? normalizedPercentageScale.map { $0 * CenterPercentageScaleCalibration.wifiScaleForCommonPercentageSize }
                    : nil
                let base = resolve(role: symbol.color, style: appearance.center.color)
                return .symbol(IconSymbolState(
                    source: symbol.source,
                    color: appearance.centerContentColor.resolvedRole(over: base),
                    scale: normalizedSizePercentage == nil
                        ? (normalizedScale ?? effectiveCenterScale ?? symbol.scale * centerScaleFactor)
                        : symbol.scale,
                    normalizedSizePercentage: normalizedSizePercentage
                ))
            case let .text(text):
                let normalizedScale = centerSource == .systemBatteryPercentage
                    ? normalizedPercentageScale.map { $0 * CenterPercentageScaleCalibration.percentageScaleForCommonSize }
                    : nil
                let base = resolve(role: text.color, style: appearance.center.color)
                return .text(IconTextState(
                    text: text.text,
                    color: appearance.centerContentColor.resolvedRole(over: base),
                    scale: normalizedSizePercentage == nil
                        ? (normalizedScale ?? effectiveCenterScale ?? text.scale * centerScaleFactor)
                        : text.scale,
                    normalizedSizePercentage: normalizedSizePercentage
                ))
            }
        }
        let footer: FooterState? = scene.footer.map { state in
            switch state {
            case let .dots(dots):
                let activeBase = resolve(role: dots.color, style: appearance.footer.color)
                let inactiveBase = resolve(role: dots.inactiveColor, style: appearance.footer.color)
                return .dots(DotsState(
                    count: dots.count,
                    activeCount: dots.activeCount,
                    color: appearance.footerColor.resolvedRole(over: activeBase),
                    strokeScale: appearance.footer.strokeScale,
                    inactiveColor: appearance.trackColor.resolvedRole(over: inactiveBase)
                ))
            case let .arc(arc):
                let activeBase = resolve(role: arc.color, style: appearance.footer.color)
                let inactiveBase = resolve(role: arc.inactiveColor, style: appearance.footer.color)
                return .arc(ArcState(
                    progress: arc.progress,
                    color: appearance.footerColor.resolvedRole(over: activeBase),
                    strokeScale: appearance.footer.strokeScale,
                    inactiveColor: appearance.trackColor.resolvedRole(over: inactiveBase)
                ))
            }
        }
        // Carry the scene-level payloads through appearance resolution: they are
        // not slot roles, and dropping them loses the #275 Bluetooth colour and
        // the battery status palette on the resolved scene.
        return IconSceneState(
            outerRing: outerRing,
            center: center,
            footer: footer,
            statusColors: scene.statusColors,
            bluetoothIconColor: scene.bluetoothIconColor,
            bottomIndicatorSource: scene.bottomIndicatorSource,
            textWeight: appearance.textWeight
        )
    }
}

private extension IconColorRole {
    var semanticRole: IconSemanticColorRole? {
        switch self {
        case .primary: .primary
        case .discharging: .primary
        case .inactive: .inactive
        case .critical: .critical
        case .lowPower: .lowPower
        case .powered: .powered
        case .connected: .connected
        case .bluetooth: .bluetooth
        case .bluetoothIcon: .bluetooth
        case .highPower: .powered
        case .custom: nil
        }
    }
}
