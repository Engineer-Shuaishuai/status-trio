struct LegacyIconPlugin: IconContentPlugin {
    let descriptor = IconContentPluginDescriptor(id: "builtin.legacy", presentations: [
        .init(id: "ring", slot: .outerRing, title: .iconDesignerSourceLegacy, isSelectable: false),
        .init(id: "center", slot: .center, title: .iconDesignerSourceLegacy, isSelectable: false),
        .init(id: "charging-status", slot: .center, title: .iconDesignerSourceLegacy, isSelectable: false),
        .init(id: "power", slot: .center, title: .iconDesignerSourceLegacy, isSelectable: false)
    ])

    func resolve(presentationID: String, context: IconContentContext) -> SourceResult<IconContentPayload> {
        if presentationID == "charging-status", !context.inputs.system.snapshot.battery.isPresent {
            return .unavailable(.unavailable)
        }
        let legacyConfiguration: IconPresentationConfiguration
        switch presentationID {
        case "charging-status":
            legacyConfiguration = Self.overridingCenterSource(.chargingStatus, in: context.legacy)
        case "power":
            legacyConfiguration = Self.overridingCenterSource(.power, in: context.legacy)
        default:
            legacyConfiguration = context.legacy
        }
        // Resolve at the scene's instant, not the wall clock: freshness checks
        // (system watts, hardware samples) must follow the `now` the caller
        // passed so a deterministic scene stays deterministic.
        let scene = IconPresentationMapper.scene(
            inputs: context.inputs.system,
            configuration: legacyConfiguration,
            now: context.now
        )
        switch presentationID {
        case "ring": return .available(.outerRing(scene.outerRing))
        case "center", "charging-status", "power":
            return .available(.center(scene.center))
        default: return .unavailable(.unavailable)
        }
    }

    private static func overridingCenterSource(
        _ centerSource: ConnectionCenterSource,
        in configuration: IconPresentationConfiguration
    ) -> IconPresentationConfiguration {
        guard configuration.connection.centerSource != centerSource else { return configuration }
        let connection = configuration.connection
        return IconPresentationConfiguration(
            battery: configuration.battery,
            connection: ConnectionIconOptions(
                showsWiFiIconForEthernet: connection.showsWiFiIconForEthernet,
                showsWiFiIconForHotspot: connection.showsWiFiIconForHotspot,
                showsWiFiIconForTemporaryConnection: connection.showsWiFiIconForTemporaryConnection,
                showsWiFiIconForInternetSharing: connection.showsWiFiIconForInternetSharing,
                centerSource: centerSource,
                centerMetric: connection.centerMetric,
                centerCustomIcon: connection.centerCustomIcon,
                centerFallback: connection.centerFallback,
                centerFallbackMetric: connection.centerFallbackMetric,
                hidesDuplicateTopMarker: connection.hidesDuplicateTopMarker,
                prioritizesNetworkErrors: connection.prioritizesNetworkErrors,
                wifiScale: connection.wifiScale
            ),
            volume: configuration.volume,
            bluetooth: configuration.bluetooth,
            iconShape: configuration.iconShape
        )
    }

    func dependencies(presentationID: String, context: IconContentDependencyContext) -> IconContentDependencies {
        return .init()
    }

    func capabilities(presentationID: String, context: IconContentDependencyContext) -> Set<IconDesignerBehaviorCapability> {
        return presentationID == "ring" ? [.systemBattery] : [.legacyBatteryPercentageInCenter, .networkRepresentation, .bluetoothOutputAppearance]
    }

}
