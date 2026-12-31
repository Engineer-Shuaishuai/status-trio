import AppKit
import Combine
import Foundation

extension SettingsStore {
    /// Every icon-related setting feeds this one publisher.
    ///
    /// The menu bar and the Dock both subscribe to it, so adding an icon setting
    /// means adding it here once instead of another subscription on each
    /// surface. That is what used to go wrong: a setting no subscription
    /// watched did not redraw the icon until the next status poll arrived, which
    /// the refresh interval spaces seconds apart.
    ///
    /// Each input appears exactly once in the chain. A setting that two option
    /// structs share — the ring stroke width — is folded in at the end, so one
    /// change publishes one fully updated appearance instead of a half-updated
    /// intermediate.
    ///
    /// The value is assembled from the delivered values rather than read back
    /// from the store, because `@Published` publishes before the stored value
    /// changes.
    var iconAppearancePublisher: AnyPublisher<StatusIconAppearance, Never> {
        Publishers.CombineLatest4(
            batteryInputsPublisher,
            connectionOptionsPublisher,
            bluetoothOptionsPublisher,
            $volumeDisplayStyle
        )
        .combineLatest($iconSize) { groups, iconSize in
            IconAppearanceGroups(
                battery: groups.0,
                connection: groups.1,
                bluetooth: groups.2,
                volumeDisplayStyle: groups.3,
                iconSize: iconSize
            )
        }
        .combineLatest($ringStrokeStyle) { groups, style in
            (groups, style.scale)
        }
        .combineLatest($wifiSymbolScale) { pair, centerScale in
            (pair.0, pair.1, centerScale)
        }
        .combineLatest(
            Publishers.CombineLatest4(
                $outerRingContent,
                $airPodsRingUsesDualRing,
                $showsAirPodsTopSymbolInRing,
                $airPodsRingFallback
            )
            .combineLatest(
                Publishers.CombineLatest($hardwareRingConfiguration, $hardwareTemperatureMonitoringEnabled)
            ) { ring, hardware in
                // Keep the stored selection intact so re-enabling temperature
                // restores it. Only the effective rendering/demand projection
                // falls back to usage while monitoring is off.
                let effectiveRing = hardware.1
                    ? hardware.0
                    : hardware.0.replacingUnavailableTemperatures()
                return (ring.0, ring.1, ring.2, ring.3, effectiveRing)
            }
            .combineLatest(
                Publishers.CombineLatest3($hardwareMonitorMetricColors, $hardwareDownloadCapMbps, $hardwareUploadCapMbps)
            ) { ring, extras in
                (ring.0, ring.1, ring.2, ring.3, ring.4, extras.0, extras.1, extras.2)
            }
            .combineLatest(
                Publishers.CombineLatest3($airPodsLeftArcColor, $airPodsRightArcColor, $airPodsSingleArcColor)
            ) { ring, colors in
                (ring.0, ring.1, ring.2, ring.3, ring.4, ring.5, ring.6, ring.7,
                 colors.0, colors.1, colors.2)
            }
        ) { triple, ring in
            var appearance = triple.0.appearance(ringStrokeScale: triple.1, centerScale: triple.2)
            appearance.outerRingContent = ring.0
            appearance.airPodsRingUsesDualRing = ring.1
            appearance.showsAirPodsTopSymbolInRing = ring.2
            appearance.airPodsRingFallback = ring.3
            appearance.hardwareRingConfiguration = ring.4
            appearance.hardwareMetricColors = ring.5
            appearance.hardwareDownloadCapMbps = ring.6
            appearance.hardwareUploadCapMbps = ring.7
            appearance.airPodsLeftArcColor = ring.8
            appearance.airPodsRightArcColor = ring.9
            appearance.airPodsSingleArcColor = ring.10
            return appearance
        }
        .combineLatest($ringShape) { appearance, shape in
            var updated = appearance
            updated.iconShape = shape
            return updated
        }
        .combineLatest($topMarkerColor, $centerContentColor) { appearance, topColor, centerColor in
            var updated = appearance
            updated.topMarkerColor = topColor
            updated.centerContentColor = centerColor
            return updated
        }
        .combineLatest($footerColor, $trackColor, $iconTextWeight) { appearance, footerColor, trackColor, textWeight in
            var updated = appearance
            updated.footerColor = footerColor
            updated.trackColor = trackColor
            updated.textWeight = textWeight
            return updated
        }
        .removeDuplicates()
        .eraseToAnyPublisher()
    }

    private var batteryInputsPublisher: AnyPublisher<BatteryAppearanceInputs, Never> {
        let states = Publishers.CombineLatest4(
            $batteryOnBatteryMarker,
            $batteryChargingMarker,
            $batteryConnectedMarker,
            $batteryNoBatteryMarker
        )
        let appearance = Publishers.CombineLatest4(
            $usesBatteryStatusColors,
            $batteryCriticalThreshold,
            $batterySymbolScale,
            $showsChargingBoltHeartbeat
        )
        let effects = Publishers.CombineLatest3(
            $showsMenuBarChargingEffect,
            $showsDockChargingEffect,
            $batterySplitGapProgress
        )
        return states
            .combineLatest(appearance)
            .combineLatest(effects)
            .map { pair, effects -> BatteryAppearanceInputs in
                let state = pair.0
                let appearanceInputs = pair.1
                return BatteryAppearanceInputs(
                    onBatteryMarker: state.0,
                    chargingMarker: state.1,
                    connectedMarker: state.2,
                    noBatteryMarker: state.3,
                    usesStatusColors: appearanceInputs.0,
                    criticalThreshold: appearanceInputs.1,
                    symbolScale: appearanceInputs.2,
                    showsChargingEffect: effects.0 || effects.1,
                    showsChargingBoltHeartbeat: appearanceInputs.3,
                    splitGapProgress: effects.2,
                    fullThreshold: Self.defaultBatteryFullThreshold,
                    batteryStatusColors: .standard,
                    monochromeChargingRing: nil
                )
            }
            .combineLatest($batteryFullThreshold) { inputs, fullThreshold in
                var updated = inputs
                updated.fullThreshold = fullThreshold
                return updated
            }
            .combineLatest($batteryStatusColors) { inputs, colors in
                var updated = inputs
                updated.batteryStatusColors = colors
                return updated
            }
            .combineLatest($monochromeChargingRing) { inputs, monochromeCharging in
                var updated = inputs
                updated.monochromeChargingRing = monochromeCharging
                return updated
            }
            .eraseToAnyPublisher()
    }

    private var connectionOptionsPublisher: AnyPublisher<ConnectionIconOptions, Never> {
        Publishers.CombineLatest3(
            Publishers.CombineLatest4(
                $showsWiFiIconForEthernet,
                $showsWiFiIconForHotspot,
                $showsWiFiIconForTemporaryConnection,
                $showsWiFiIconForInternetSharing
            ),
            Publishers.CombineLatest4(
                $connectionCenterSource,
                $prioritizesNetworkErrors,
                $connectionCenterMetric,
                $connectionCenterCustomIcon
            ),
            Publishers.CombineLatest3(
                $connectionCenterFallback,
                $connectionCenterFallbackMetric,
                $hidesDuplicateTopMarker
            )
        )
        .map { wifiFlags, centerPrimary, centerFallbackOptions in
            ConnectionIconOptions(
                showsWiFiIconForEthernet: wifiFlags.0,
                showsWiFiIconForHotspot: wifiFlags.1,
                showsWiFiIconForTemporaryConnection: wifiFlags.2,
                showsWiFiIconForInternetSharing: wifiFlags.3,
                centerSource: centerPrimary.0,
                centerMetric: centerPrimary.2,
                centerCustomIcon: centerPrimary.3,
                centerFallback: centerFallbackOptions.0,
                centerFallbackMetric: centerFallbackOptions.1,
                hidesDuplicateTopMarker: centerFallbackOptions.2,
                prioritizesNetworkErrors: centerPrimary.1,
                wifiScale: 1.0
            )
        }
        .removeDuplicates()
        .eraseToAnyPublisher()
    }

    private var bluetoothOptionsPublisher: AnyPublisher<BluetoothAudioIconOptions, Never> {
        Publishers.CombineLatest4(
            $bluetoothIconColor,
            $usesBluetoothAudioVolumeColor,
            $bluetoothNetworkIconSymbolName,
            $bluetoothVolumeColor
        )
        .combineLatest($bluetoothAudioIconChoiceRawValue) { values, choiceRawValue in
            let volumeColorRole: IconColorRole? = {
                switch values.3 {
                case .automatic: return nil
                case let .custom(color): return .custom(color)
                }
            }()
            return BluetoothAudioIconOptions(
                iconColor: values.0,
                usesVolumeColor: values.1,
                networkIconSymbolOverride: values.2,
                iconChoice: BluetoothAudioIconChoice.persisted(choiceRawValue) { symbol in
                    SymbolFallback.isAvailable(symbol)
                },
                volumeColorRole: volumeColorRole
            )
        }
        .removeDuplicates()
        .eraseToAnyPublisher()
    }
}

/// The battery settings that are not shared with another option group, carried
/// with names so the `CombineLatest` chain never destructures nested tuples.
private struct BatteryAppearanceInputs {
    var onBatteryMarker: BatteryTopMarker
    var chargingMarker: BatteryTopMarker
    var connectedMarker: BatteryTopMarker
    var noBatteryMarker: BatteryTopMarker
    var usesStatusColors: Bool
    var criticalThreshold: Double
    var symbolScale: Double
    var showsChargingEffect: Bool
    var showsChargingBoltHeartbeat: Bool
    var splitGapProgress: Bool
    var fullThreshold: Double
    var batteryStatusColors: BatteryStatusColors
    var monochromeChargingRing: Bool?

    func options(ringStrokeScale: Double) -> BatteryIconOptions {
        BatteryIconOptions(
            showsChargingEffect: showsChargingEffect,
            showsChargingBoltHeartbeat: showsChargingBoltHeartbeat,
            splitGapProgress: splitGapProgress,
            usesStatusColors: usesStatusColors,
            criticalThreshold: Int(criticalThreshold.rounded()),
            fullThreshold: Int(fullThreshold.rounded()),
            textScale: symbolScale * BatteryIconOptions.defaultTextScale,
            ringStrokeScale: ringStrokeScale,
            batteryStatusColors: batteryStatusColors,
            onBatteryMarker: onBatteryMarker,
            chargingMarker: chargingMarker,
            connectedMarker: connectedMarker,
            noBatteryMarker: noBatteryMarker,
            monochromeCharging: monochromeChargingRing
        )
    }
}

/// Everything the appearance needs before the shared ring stroke width is known.
private struct IconAppearanceGroups {
    var battery: BatteryAppearanceInputs
    var connection: ConnectionIconOptions
    var bluetooth: BluetoothAudioIconOptions
    var volumeDisplayStyle: VolumeDisplayStyle
    var iconSize: Double

    func appearance(ringStrokeScale: Double, centerScale: Double) -> StatusIconAppearance {
        let scaledConnection = ConnectionIconOptions(
            showsWiFiIconForEthernet: connection.showsWiFiIconForEthernet,
            showsWiFiIconForHotspot: connection.showsWiFiIconForHotspot,
            showsWiFiIconForTemporaryConnection: connection.showsWiFiIconForTemporaryConnection,
            showsWiFiIconForInternetSharing: connection.showsWiFiIconForInternetSharing,
            centerSource: connection.centerSource,
            centerMetric: connection.centerMetric,
            centerCustomIcon: connection.centerCustomIcon,
            centerFallback: connection.centerFallback,
            centerFallbackMetric: connection.centerFallbackMetric,
            hidesDuplicateTopMarker: connection.hidesDuplicateTopMarker,
            prioritizesNetworkErrors: connection.prioritizesNetworkErrors,
            wifiScale: centerScale
        )
        let scaledBluetooth = BluetoothAudioIconOptions(
            iconColor: bluetooth.iconColor,
            usesVolumeColor: bluetooth.usesVolumeColor,
            symbolScale: centerScale,
            networkIconSymbolOverride: bluetooth.networkIconSymbolOverride,
            iconChoice: bluetooth.iconChoice
        )
        return StatusIconAppearance(
            iconSize: iconSize,
            batteryOptions: battery.options(ringStrokeScale: ringStrokeScale),
            connectionOptions: scaledConnection,
            volumeOptions: VolumeIconOptions(
                displayStyle: volumeDisplayStyle,
                ringStrokeScale: ringStrokeScale
            ),
            bluetoothAudioOptions: scaledBluetooth
        )
    }
}
