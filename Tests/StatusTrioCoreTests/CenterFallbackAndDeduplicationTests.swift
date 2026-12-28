import XCTest
import Combine
@testable import StatusTrioCore

@MainActor
final class CenterFallbackAndDeduplicationTests: XCTestCase {
    private func makeIsolatedStore() throws -> (SettingsStore, UserDefaults, String) {
        let suite = "StatusTrioCoreTests.CenterFallback.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let store = SettingsStore(defaults: defaults)
        return (store, defaults, suite)
    }

    private func makeHardwareSnapshot(now: Date) -> HardwareMetricsSnapshot {
        var snapshot = HardwareMetricsSnapshot()
        snapshot.samples[.cpuUsage] = HardwareMetricSample(
            value: 42, unit: .percent, sampledAt: now, source: .mach, availability: .measured
        )
        snapshot.samples[.cpuTemperature] = HardwareMetricSample(
            value: 58, unit: .celsius, sampledAt: now, source: .smc, availability: .measured
        )
        snapshot.samples[.gpuTemperature] = HardwareMetricSample(
            value: 49, unit: .celsius, sampledAt: now, source: .smc, availability: .measured
        )
        snapshot.memoryPressure = MemoryPressureReading(
            level: .normal, percent: 35, sampledAt: now
        )
        return snapshot
    }

    private func makeStatusSnapshot(
        batteryPresent: Bool = true,
        batteryPercentage: Int = 72,
        isCharging: Bool = false,
        isConnectedToPower: Bool = false,
        bluetoothConnected: Bool = false,
        networkOffline: Bool = false
    ) -> StatusSnapshot {
        let device: AudioOutputDevice? = bluetoothConnected
            ? AudioOutputDevice(
                id: 1,
                name: "AirPods Pro",
                isCurrent: true,
                transport: .bluetooth
            )
            : AudioOutputDevice(
                id: 2,
                name: "MacBook Pro Speakers",
                isCurrent: true,
                transport: .builtIn
            )
        return StatusSnapshot(
            battery: BatteryStatus(
                rawPercentage: batteryPresent ? batteryPercentage : nil,
                isPresent: batteryPresent,
                isCharging: isCharging,
                isCharged: false,
                isLowPowerMode: false,
                isConnectedToPower: isConnectedToPower
            ),
            wifi: WiFiStatus(
                state: networkOffline ? .notAssociated : .connected,
                rssi: networkOffline ? nil : -55,
                ssid: networkOffline ? nil : "Office"
            ),
            connection: networkOffline ? .offline : .wifi,
            volume: VolumeStatus(
                scalar: 0.5,
                isMuted: false,
                deviceName: device?.name,
                currentDevice: device
            )
        )
    }

    private func resolveScene(
        store: SettingsStore,
        snapshot: StatusSnapshot,
        hardwareSnapshot: HardwareMetricsSnapshot,
        now: Date
    ) -> IconResolutionOutput {
        let configuration = store.derivedIconConfigurationFromSettings()
        let runtimeOptions = store.iconRuntimePresentationOptions
        let systemInputs = IconPresentationInputs(
            snapshot: snapshot,
            audioIcon: snapshot.volume.currentDevice?.isBluetoothAudio == true
                ? .symbol(name: "airpodspro", variableValue: nil, fallback: "headphones")
                : nil,
            runtimeOptions: runtimeOptions,
            bottomIndicatorSource: runtimeOptions.bottomIndicatorSource,
            bottomIndicatorMetric: runtimeOptions.bottomIndicatorMetric,
            centerMetric: runtimeOptions.connectionCenterMetric,
            centerFallbackMetric: runtimeOptions.connectionCenterFallbackMetric,
            hidesDuplicateTopMarker: runtimeOptions.hidesDuplicateTopMarker,
            bottomIndicatorStyle: runtimeOptions.bottomIndicatorStyle
        )
        let resolutionInputs = IconResolutionInputs(
            system: systemInputs,
            sources: IconSourceSnapshot(availability: [:], hardwareMetrics: hardwareSnapshot)
        )
        return IconCompositionResolver.resolve(
            inputs: resolutionInputs,
            configuration: configuration,
            now: now
        )
    }

    func testBluetoothFallbackToHardwareMetricHidesDuplicateTopAndRestoresWhenConnected() throws {
        let (store, defaults, suite) = try makeIsolatedStore()
        defer { defaults.removeTestSuite(named: suite) }

        store.hardwareTemperatureMonitoringEnabled = true
        store.outerRingContent = .hardwareMonitor
        store.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage,
            topContent: .value(.cpuTemperature)
        )
        store.connectionCenterSource = .bluetoothDevice
        store.connectionCenterFallback = .hardwareMetric
        store.connectionCenterFallbackMetric = .cpuTemperature
        store.hidesDuplicateTopMarker = true

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let hw = makeHardwareSnapshot(now: now)

        // Disconnected: center shows CPU temp (58°), outer ring hides duplicate top marker and closes gap.
        let disconnected = resolveScene(
            store: store,
            snapshot: makeStatusSnapshot(bluetoothConnected: false),
            hardwareSnapshot: hw,
            now: now
        )
        XCTAssertEqual(disconnected.trace.center.role, .fallback)
        XCTAssertEqual(disconnected.trace.center.selectedSourceID, CenterSource.hardwareMetric.rawValue)
        if case let .text(textState) = disconnected.scene.center {
            XCTAssertTrue(textState.text.contains("58"))
        } else {
            XCTFail("Expected text center showing CPU temperature, got \(String(describing: disconnected.scene.center))")
        }
        XCTAssertNil(disconnected.scene.outerRing?.accessory)
        XCTAssertEqual(disconnected.scene.outerRing?.gap, .closed)

        // Connected: center shows Bluetooth glyph, outer ring restores CPU temp at the top.
        let connected = resolveScene(
            store: store,
            snapshot: makeStatusSnapshot(bluetoothConnected: true),
            hardwareSnapshot: hw,
            now: now
        )
        XCTAssertEqual(connected.trace.center.role, .primary)
        if case .symbol = connected.scene.center {
        } else {
            XCTFail("Expected Bluetooth symbol in center")
        }
        XCTAssertEqual(connected.scene.outerRing?.gap, .value)
        if case let .text(topText) = connected.scene.outerRing?.accessory {
            XCTAssertTrue(topText.text.contains("58"))
        } else {
            XCTFail("Expected restored top CPU temperature")
        }

        // Offline override: network warning takes center, so top CPU temp stays visible.
        let offline = resolveScene(
            store: store,
            snapshot: makeStatusSnapshot(bluetoothConnected: false, networkOffline: true),
            hardwareSnapshot: hw,
            now: now
        )
        XCTAssertEqual(offline.trace.center.reason, .overridden(.networkProblem))
        XCTAssertEqual(offline.scene.outerRing?.gap, .value)
        XCTAssertNotNil(offline.scene.outerRing?.accessory)
    }

    func testFollowTopMarkerTracksOuterRingTopAndFallsBackToNetworkWhenHidden() throws {
        let (store, defaults, suite) = try makeIsolatedStore()
        defer { defaults.removeTestSuite(named: suite) }

        store.hardwareTemperatureMonitoringEnabled = true
        store.outerRingContent = .hardwareMonitor
        store.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage,
            topContent: .value(.gpuTemperature)
        )
        store.connectionCenterSource = .bluetoothDevice
        store.connectionCenterFallback = .followTopMarker
        store.hidesDuplicateTopMarker = true

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let hw = makeHardwareSnapshot(now: now)

        let gpuResult = resolveScene(
            store: store,
            snapshot: makeStatusSnapshot(bluetoothConnected: false),
            hardwareSnapshot: hw,
            now: now
        )
        if case let .text(centerText) = gpuResult.scene.center {
            XCTAssertTrue(centerText.text.contains("49"))
        } else {
            XCTFail("Expected GPU temperature in center")
        }
        XCTAssertNil(gpuResult.scene.outerRing?.accessory)
        XCTAssertEqual(gpuResult.scene.outerRing?.gap, .closed)

        // Switching top marker to memory pressure moves memory pressure to center.
        store.hardwareRingConfiguration.topContent = .memoryPressure
        let memResult = resolveScene(
            store: store,
            snapshot: makeStatusSnapshot(bluetoothConnected: false),
            hardwareSnapshot: hw,
            now: now
        )
        if case let .text(centerText) = memResult.scene.center {
            XCTAssertEqual(centerText.text, "35")
        } else {
            XCTFail("Expected memory pressure in center")
        }
        XCTAssertNil(memResult.scene.outerRing?.accessory)

        // Hiding top marker falls back to network instead of leaving center blank.
        store.hardwareRingConfiguration.topContent = .hidden
        let hiddenTopResult = resolveScene(
            store: store,
            snapshot: makeStatusSnapshot(bluetoothConnected: false),
            hardwareSnapshot: hw,
            now: now
        )
        XCTAssertEqual(hiddenTopResult.trace.center.selectedSourceID, CenterSource.network.rawValue)
    }

    func testHideDuplicateTopMarkerAppliesToDirectPrimaryMetricAndRespectsToggle() throws {
        let (store, defaults, suite) = try makeIsolatedStore()
        defer { defaults.removeTestSuite(named: suite) }

        store.hardwareTemperatureMonitoringEnabled = true
        store.outerRingContent = .hardwareMonitor
        store.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage,
            topContent: .value(.cpuTemperature)
        )
        store.connectionCenterSource = .hardwareMetric
        store.connectionCenterMetric = .cpuTemperature
        store.hidesDuplicateTopMarker = true

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let hw = makeHardwareSnapshot(now: now)

        let deduped = resolveScene(
            store: store,
            snapshot: makeStatusSnapshot(),
            hardwareSnapshot: hw,
            now: now
        )
        XCTAssertNil(deduped.scene.outerRing?.accessory)
        XCTAssertEqual(deduped.scene.outerRing?.gap, .closed)

        store.hidesDuplicateTopMarker = false
        let duplicated = resolveScene(
            store: store,
            snapshot: makeStatusSnapshot(),
            hardwareSnapshot: hw,
            now: now
        )
        XCTAssertNotNil(duplicated.scene.outerRing?.accessory)
        XCTAssertEqual(duplicated.scene.outerRing?.gap, .value)
    }

    func testBatteryAndChargingSourcesUseConfiguredFallbackOnDesktopMac() throws {
        let (store, defaults, suite) = try makeIsolatedStore()
        defer { defaults.removeTestSuite(named: suite) }

        store.outerRingContent = .hardwareMonitor
        store.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage,
            topContent: .value(.cpuUsage)
        )
        store.connectionCenterSource = .batteryPercentage
        store.connectionCenterFallback = .hardwareMetric
        store.connectionCenterFallbackMetric = .cpuUsage
        store.hidesDuplicateTopMarker = true

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let hw = makeHardwareSnapshot(now: now)
        let desktopSnapshot = makeStatusSnapshot(batteryPresent: false)

        let batteryFallback = resolveScene(
            store: store,
            snapshot: desktopSnapshot,
            hardwareSnapshot: hw,
            now: now
        )
        XCTAssertEqual(batteryFallback.trace.center.role, .fallback)
        if case let .text(textState) = batteryFallback.scene.center {
            XCTAssertEqual(textState.text, "42")
        } else {
            XCTFail("Expected CPU usage in center for desktop Mac fallback")
        }
        XCTAssertNil(batteryFallback.scene.outerRing?.accessory)

        // Charging status on a desktop Mac also falls through to configured fallback.
        store.connectionCenterSource = .chargingStatus
        store.connectionCenterFallback = .followTopMarker
        let chargingFallback = resolveScene(
            store: store,
            snapshot: desktopSnapshot,
            hardwareSnapshot: hw,
            now: now
        )
        XCTAssertEqual(chargingFallback.trace.center.role, .fallback)
        if case let .text(textState) = chargingFallback.scene.center {
            XCTAssertEqual(textState.text, "42")
        } else {
            XCTFail("Expected followed top metric in center for desktop chargingStatus fallback")
        }
        XCTAssertNil(chargingFallback.scene.outerRing?.accessory)
    }

    func testSystemBatteryOuterRingHidesDuplicatePercentageWhenBluetoothFallsBackToBattery() throws {
        let (store, defaults, suite) = try makeIsolatedStore()
        defer { defaults.removeTestSuite(named: suite) }

        store.outerRingContent = .systemBattery
        store.batteryOnBatteryMarker = .percentage
        store.connectionCenterSource = .bluetoothDevice
        store.connectionCenterFallback = .batteryPercentage
        store.hidesDuplicateTopMarker = true

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let hw = makeHardwareSnapshot(now: now)

        let disconnected = resolveScene(
            store: store,
            snapshot: makeStatusSnapshot(batteryPercentage: 72, bluetoothConnected: false),
            hardwareSnapshot: hw,
            now: now
        )
        if case let .text(centerText) = disconnected.scene.center {
            XCTAssertEqual(centerText.text, "72")
        } else {
            XCTFail("Expected battery percentage in center")
        }
        XCTAssertNil(disconnected.scene.outerRing?.accessory)
        XCTAssertEqual(disconnected.scene.outerRing?.gap, .closed)

        let connected = resolveScene(
            store: store,
            snapshot: makeStatusSnapshot(batteryPercentage: 72, bluetoothConnected: true),
            hardwareSnapshot: hw,
            now: now
        )
        XCTAssertEqual(connected.scene.outerRing?.gap, .value)
        XCTAssertNotNil(connected.scene.outerRing?.accessory)
    }

    func testNoneFallbackLeavesCenterBlank() throws {
        let (store, defaults, suite) = try makeIsolatedStore()
        defer { defaults.removeTestSuite(named: suite) }

        store.connectionCenterSource = .bluetoothDevice
        store.connectionCenterFallback = .none

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let result = resolveScene(
            store: store,
            snapshot: makeStatusSnapshot(bluetoothConnected: false),
            hardwareSnapshot: .empty,
            now: now
        )
        XCTAssertNil(result.scene.center)
    }

    func testDemandAndTransferPreserveFallbackSettings() throws {
        let (source, sourceDefaults, sourceSuite) = try makeIsolatedStore()
        let (target, targetDefaults, targetSuite) = try makeIsolatedStore()
        defer {
            sourceDefaults.removeTestSuite(named: sourceSuite)
            targetDefaults.removeTestSuite(named: targetSuite)
        }

        source.hardwareTemperatureMonitoringEnabled = true
        source.connectionCenterSource = .bluetoothDevice
        source.connectionCenterFallback = .hardwareMetric
        source.connectionCenterFallbackMetric = .cpuTemperature
        source.hidesDuplicateTopMarker = false

        var fields = IconLayerFields(settings: source)
        fields.outerRingContent = .systemBattery
        let demanded = MenuBarInstanceDemandCoordinator.ringMetricSet(for: fields)
        XCTAssertTrue(demanded.contains(.cpuTemperature))

        XCTAssertTrue(ConnectionCenterSource.bluetoothDevice.needsPowerSampling(fallback: .power))
        XCTAssertTrue(ConnectionCenterSource.bluetoothDevice.needsInputSource(fallback: .inputSource))
        XCTAssertFalse(ConnectionCenterSource.network.needsPowerSampling(fallback: .power))

        let snapshot = SettingsPreferenceCatalog.snapshot(source)
        SettingsPreferenceCatalog.apply(snapshot, to: target)
        XCTAssertEqual(target.connectionCenterFallback, .hardwareMetric)
        XCTAssertEqual(target.connectionCenterFallbackMetric, .cpuTemperature)
        XCTAssertEqual(target.hidesDuplicateTopMarker, false)
    }

    func testIconPresentationPublisherPreservesFallbackAndDuplicateTopToggleForLiveMenuBar() throws {
        let (store, defaults, suite) = try makeIsolatedStore()
        defer { defaults.removeTestSuite(named: suite) }

        var published: [IconPresentationSettings] = []
        let cancellable = store.iconPresentationPublisher.sink { published.append($0) }
        defer { cancellable.cancel() }

        store.hardwareTemperatureMonitoringEnabled = true
        store.outerRingContent = .hardwareMonitor
        store.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage,
            topContent: .value(.cpuTemperature)
        )
        store.connectionCenterSource = .bluetoothDevice
        store.connectionCenterFallback = .followTopMarker
        store.connectionCenterFallbackMetric = .gpuTemperature
        store.hidesDuplicateTopMarker = false

        let latest = try XCTUnwrap(published.last)
        XCTAssertEqual(latest.configuration.connection.centerFallback, .followTopMarker)
        XCTAssertEqual(latest.configuration.connection.centerFallbackMetric, .gpuTemperature)
        XCTAssertEqual(latest.configuration.connection.hidesDuplicateTopMarker, false)
        XCTAssertEqual(latest.runtimeOptions?.connectionCenterFallback, .followTopMarker)
        XCTAssertEqual(latest.runtimeOptions?.connectionCenterFallbackMetric, .gpuTemperature)
        XCTAssertEqual(latest.runtimeOptions?.hidesDuplicateTopMarker, false)

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let hw = makeHardwareSnapshot(now: now)
        let systemInputs = IconPresentationInputs(
            snapshot: makeStatusSnapshot(bluetoothConnected: false),
            audioIcon: nil,
            runtimeOptions: latest.runtimeOptions,
            sources: IconSourceSnapshot(availability: [:], hardwareMetrics: hw),
            centerMetric: latest.runtimeOptions?.connectionCenterMetric ?? .cpuUsage,
            centerFallbackMetric: latest.runtimeOptions?.connectionCenterFallbackMetric ?? .cpuUsage,
            hidesDuplicateTopMarker: latest.runtimeOptions?.hidesDuplicateTopMarker ?? true
        )
        let resolved = IconCompositionResolver.resolve(
            inputs: IconResolutionInputs(system: systemInputs, sources: systemInputs.sources),
            configuration: latest.iconConfiguration,
            now: now,
            bindings: latest.slotBindings
        )
        XCTAssertEqual(resolved.trace.center.role, .fallback)
        if case let .text(centerText) = resolved.scene.center {
            XCTAssertTrue(centerText.text.contains("58"))
        } else {
            XCTFail("Expected live menu-bar fallback to show CPU temperature, got \(String(describing: resolved.scene.center))")
        }
        XCTAssertNotNil(resolved.scene.outerRing?.accessory, "hidesDuplicateTopMarker = false should keep top marker visible")

        store.hidesDuplicateTopMarker = true
        let dedupedSettings = try XCTUnwrap(published.last)
        let dedupedInputs = IconPresentationInputs(
            snapshot: makeStatusSnapshot(bluetoothConnected: false),
            audioIcon: nil,
            runtimeOptions: dedupedSettings.runtimeOptions,
            sources: IconSourceSnapshot(availability: [:], hardwareMetrics: hw),
            centerMetric: dedupedSettings.runtimeOptions?.connectionCenterMetric ?? .cpuUsage,
            centerFallbackMetric: dedupedSettings.runtimeOptions?.connectionCenterFallbackMetric ?? .cpuUsage,
            hidesDuplicateTopMarker: dedupedSettings.runtimeOptions?.hidesDuplicateTopMarker ?? true
        )
        let dedupedResolved = IconCompositionResolver.resolve(
            inputs: IconResolutionInputs(system: dedupedInputs, sources: dedupedInputs.sources),
            configuration: dedupedSettings.iconConfiguration,
            now: now,
            bindings: dedupedSettings.slotBindings
        )
        XCTAssertNil(dedupedResolved.scene.outerRing?.accessory, "hidesDuplicateTopMarker = true should hide duplicate top marker")
        XCTAssertEqual(dedupedResolved.scene.outerRing?.gap, .closed)
    }
}
