struct SystemBatteryIconPlugin: IconContentPlugin {
    let descriptor = IconContentPluginDescriptor(id: "builtin.system-battery", presentations: [
        .init(id: "ring", slot: .outerRing, title: .iconDesignerSourceSystemBattery, isSelectable: true, summary: .iconDesignerBatterySummary),
        .init(id: "percentage", slot: .center, title: .iconDesignerSourceBatteryPercentage, isSelectable: true, summary: .iconDesignerBatterySummary),
        .init(id: "footer", slot: .footer, title: .iconDesignerSourceSystemBattery, isSelectable: true, summary: .iconDesignerBatterySummary)
    ])

    func resolve(presentationID: String, context: IconContentContext) -> SourceResult<IconContentPayload> {
        let battery = context.inputs.system.snapshot.battery
        let sourceID = presentationID == "ring" ? RingSource.systemBattery.rawValue : CenterSource.systemBatteryPercentage.rawValue
        let availability = context.inputs.sources.result(for: sourceID,
            default: presentationID == "ring" || battery.isPresent ? .available(true) : .unavailable(.unavailable))
        if case let .unavailable(reason) = availability { return .unavailable(reason) }
        switch presentationID {
        case "ring":
            var ringConfiguration = context.legacy
            if context.hidesDuplicateTopMarker,
               context.resolvedCenterSemantic == .chargingStatus,
               ringConfiguration.connection.centerSource != .chargingStatus {
                let connection = ringConfiguration.connection
                ringConfiguration = IconPresentationConfiguration(
                    battery: ringConfiguration.battery,
                    connection: ConnectionIconOptions(
                        showsWiFiIconForEthernet: connection.showsWiFiIconForEthernet,
                        showsWiFiIconForHotspot: connection.showsWiFiIconForHotspot,
                        showsWiFiIconForTemporaryConnection: connection.showsWiFiIconForTemporaryConnection,
                        showsWiFiIconForInternetSharing: connection.showsWiFiIconForInternetSharing,
                        centerSource: .chargingStatus,
                        centerMetric: connection.centerMetric,
                        centerCustomIcon: connection.centerCustomIcon,
                        centerFallback: connection.centerFallback,
                        centerFallbackMetric: connection.centerFallbackMetric,
                        hidesDuplicateTopMarker: connection.hidesDuplicateTopMarker,
                        prioritizesNetworkErrors: connection.prioritizesNetworkErrors,
                        wifiScale: connection.wifiScale
                    ),
                    volume: ringConfiguration.volume,
                    bluetooth: ringConfiguration.bluetooth,
                    iconShape: ringConfiguration.iconShape
                )
            }
            let suppressesTopMarker = context.hidesDuplicateTopMarker
                && CenterFallbackAndDeduplication.duplicatesSystemBatteryTopMarker(
                    battery: battery,
                    options: ringConfiguration.battery,
                    centerSemantic: context.resolvedCenterSemantic
                )
            return .available(.outerRing(
                IconPresentationMapper.scene(
                    inputs: context.inputs.system,
                    configuration: ringConfiguration,
                    suppressesTopMarker: suppressesTopMarker
                ).outerRing
            ))
        case "percentage":
            // Numeric centre modes share one size rule on main: the Wi-Fi Icon
            // Size scale, so switching between percentage/watts does not resize
            // the number. Use the same source the legacy mapper does.
            return .available(.center(battery.isPresent ? .text(IconTextState(text: "\(battery.percentage)", color: .primary,
                scale: context.legacy.connection.wifiScale)) : nil))
        case "footer":
            var systemInputs = context.inputs.system
            systemInputs.bottomIndicatorSource = .battery
            return .available(.footer(IconPresentationMapper.scene(
                inputs: systemInputs, configuration: context.legacy).footer))
        default: return .unavailable(.unavailable)
        }
    }

    func dependencies(presentationID: String, context: IconContentDependencyContext) -> IconContentDependencies {
        return .init(samples: [.macBattery])
    }

    func capabilities(presentationID: String, context: IconContentDependencyContext) -> Set<IconDesignerBehaviorCapability> {
        return presentationID == "ring" ? [.systemBattery] : []
    }

}
