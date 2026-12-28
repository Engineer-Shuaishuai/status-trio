import Foundation

enum CenterResolver {
    static func resolve(inputs: IconResolutionInputs, configuration: IconConfigurationV1,
                        legacy: IconPresentationConfiguration, now: Date = .now,
                        effectiveRingSource: RingSource? = nil,
                        bindingSelection: IconSlotBindingSelection? = nil,
                        registry: IconContentPluginRegistry = BuiltinIconPlugins.makeRegistry()) -> (state: CenterState?, trace: SlotResolutionTrace, source: CenterSource?, resolvedMetric: HardwareMonitorMetric?) {
        let context = IconContentContext(inputs: inputs, configuration: configuration, legacy: legacy, now: now)
        let snapshot = inputs.system.snapshot
        if configuration.composition.centerOverride.networkProblemOverridesPrimary,
           StatusMappings.isNetworkOffline(wifi: snapshot.wifi, connection: snapshot.connection),
           let binding = IconContentLegacyAdapter.binding(for: CenterSource.network) {
            var overrideContext = context
            overrideContext.isAlertOverride = true
            switch registry.resolve(binding, for: .center, context: overrideContext) {
            case let .available(.center(state)):
                return (state, .init(selectedSourceID: CenterSource.network.rawValue, role: .primary,
                    primaryFailure: nil, reason: .overridden(.networkProblem)), .network, nil)
            case let .unavailable(reason):
                return (nil, .init(selectedSourceID: nil, role: .none, primaryFailure: reason, reason: .none), nil, nil)
            default: return (nil, .empty, nil, nil)
            }
        }
        let selection = bindingSelection ?? .init(
            primary: IconContentLegacyAdapter.binding(for: configuration.composition.center.primary),
            fallback: configuration.composition.center.fallback.flatMap(IconContentLegacyAdapter.binding(for:)))
        var resolvedFallback = selection.fallback
        var fallbackContext = context
        var fallbackHardwareMetric: HardwareMonitorMetric?
        let hasExternalFallback = selection.fallback?.isExternalSource == true
        if !hasExternalFallback, legacy.connection.centerSource.supportsConfigurableFallback {
            let ringSource = effectiveRingSource ?? configuration.composition.outerRing.primary
            let target = CenterFallbackAndDeduplication.resolveFallbackTarget(
                primarySource: legacy.connection.centerSource,
                fallback: legacy.connection.centerFallback,
                fallbackMetric: legacy.connection.centerFallbackMetric,
                effectiveRingSource: ringSource,
                hardwareRing: configuration.behaviors.hardwareRing,
                batteryOptions: legacy.battery,
                battery: snapshot.battery
            )
            resolvedFallback = IconContentLegacyAdapter.binding(for: target.source)
            fallbackHardwareMetric = target.hardwareMetric
            if let metric = target.hardwareMetric {
                fallbackContext.centerMetricOverride = metric
            }
        }
        let output = IconPluginSlotResolver.resolve(
            primary: selection.primary,
            fallback: resolvedFallback,
            slot: .center,
            context: context,
            fallbackContext: fallbackContext,
            registry: registry
        )
        let source = output.binding.flatMap { IconContentLegacyAdapter.centerSource(for: $0) }
        let resolvedMetric: HardwareMonitorMetric?
        if source == .hardwareMetric {
            resolvedMetric = output.trace.role == .fallback
                ? (fallbackHardwareMetric ?? inputs.system.centerFallbackMetric)
                : inputs.system.centerMetric
        } else {
            resolvedMetric = nil
        }
        guard case let .center(state) = output.payload else {
            return (nil, output.trace, source, resolvedMetric)
        }
        return (state, output.trace, source, resolvedMetric)
    }
}
