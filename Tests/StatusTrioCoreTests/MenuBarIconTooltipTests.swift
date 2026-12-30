import XCTest
@testable import StatusTrioCore

@MainActor
final class MenuBarIconTooltipTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testThreeRegionHitTestingUsesVisibleIconRegions() {
        let descriptor = MenuBarIconTooltipDescriptor(sections: [
            section(.top, "top"),
            section(.center, "center"),
            section(.bottom, "bottom"),
        ])
        let frame = NSRect(x: 100, y: 800, width: 24, height: 100)

        XCTAssertEqual(descriptor.region(at: NSPoint(x: 112, y: 890), in: frame), .top)
        XCTAssertEqual(descriptor.region(at: NSPoint(x: 112, y: 850), in: frame), .center)
        XCTAssertEqual(descriptor.region(at: NSPoint(x: 112, y: 810), in: frame), .bottom)
        XCTAssertNil(descriptor.region(at: NSPoint(x: 99, y: 850), in: frame))
    }

    func testTwoVisibleRegionsSplitTheFrameWithoutAnEmptyMiddle() {
        let descriptor = MenuBarIconTooltipDescriptor(sections: [
            section(.top, "top"),
            section(.bottom, "bottom"),
        ])
        let frame = NSRect(x: 0, y: 0, width: 24, height: 100)

        XCTAssertEqual(descriptor.region(at: NSPoint(x: 12, y: 75), in: frame), .top)
        XCTAssertEqual(descriptor.region(at: NSPoint(x: 12, y: 25), in: frame), .bottom)
    }

    func testTwoRegionsIncludingCenterNeverSelectTheMissingRegion() {
        let frame = NSRect(x: 0, y: 0, width: 24, height: 100)
        let centerAndBottom = MenuBarIconTooltipDescriptor(sections: [
            section(.center, "center"),
            section(.bottom, "bottom"),
        ])
        XCTAssertEqual(centerAndBottom.region(at: NSPoint(x: 12, y: 75), in: frame), .center)
        XCTAssertEqual(centerAndBottom.region(at: NSPoint(x: 12, y: 25), in: frame), .bottom)

        let topAndCenter = MenuBarIconTooltipDescriptor(sections: [
            section(.top, "top"),
            section(.center, "center"),
        ])
        XCTAssertEqual(topAndCenter.region(at: NSPoint(x: 12, y: 75), in: frame), .top)
        XCTAssertEqual(topAndCenter.region(at: NSPoint(x: 12, y: 25), in: frame), .center)
    }

    func testSingleLineTextUsesOneCenterRegionAndDoubleLineUsesBothRows() {
        let top = MenuBarLine(elements: [
            MenuBarElement(content: .metric(.cpuUsage)),
            MenuBarElement(content: .text("CPU")),
        ])
        let bottom = MenuBarLine(elements: [MenuBarElement(content: .metric(.networkDownload))])
        let readings: [MenuBarMetricID: MenuBarMetricReading] = [
            .cpuUsage: MenuBarMetricReading(text: "42%", value: 42, availability: .measured),
            .networkDownload: MenuBarMetricReading(text: "1.2 MB/s", value: 1_200_000, availability: .measured),
        ]

        let double = MenuBarIconTooltipBuilder.text(
            MenuBarLineContent(layoutMode: .doubleLine, top: top, bottom: bottom),
            readings: readings
        )
        XCTAssertEqual(double.sections.map(\.region), [.top, .bottom])
        XCTAssertEqual(double.sections[0].rows.map(\.value), ["42%", nil])
        XCTAssertEqual(double.sections[1].rows.map(\.value), ["1.2 MB/s"])

        let single = MenuBarIconTooltipBuilder.text(
            MenuBarLineContent(layoutMode: .singleLine, top: top),
            readings: readings
        )
        XCTAssertEqual(single.sections.map(\.region), [.center])
        XCTAssertEqual(
            single.region(at: NSPoint(x: 5, y: 1), in: NSRect(x: 0, y: 0, width: 10, height: 12)),
            .center
        )
    }

    func testCenterFallbackDescribesTheResolvedNetworkSource() {
        var configuration = IconConfigurationV1.classic
        configuration.composition.center = SlotSelection(primary: .inputSource, fallback: .network)
        let inputs = IconPresentationInputs(snapshot: PresentationFixtures.snapshot(), audioIcon: nil)

        let resolution = IconCompositionResolver.resolve(
            inputs: IconResolutionInputs(system: inputs, sources: inputs.sources),
            configuration: configuration,
            now: now
        )
        let descriptor = MenuBarIconTooltipBuilder.resolved(
            configuration: configuration,
            inputs: inputs,
            resolution: resolution,
            now: now,
            registry: BuiltinIconPlugins.makeRegistry()
        )

        XCTAssertEqual(resolution.trace.center.role, .fallback)
        XCTAssertEqual(resolution.centerSource, .network)
        let row = row("center", in: .center, descriptor: descriptor)
        XCTAssertNotNil(row?.titleKey)
        XCTAssertNil(row?.customTitle)
    }

    func testHardwareDualRingListsBothMetricsAndReadings() {
        var configuration = IconConfigurationV1.classic
        configuration.composition.outerRing.primary = .hardwareMonitor
        configuration.behaviors.hardwareRing.layout = .dual
        configuration.behaviors.hardwareRing.primaryMetric = .cpuUsage
        configuration.behaviors.hardwareRing.secondaryMetric = .gpuUsage
        var inputs = IconPresentationInputs(snapshot: PresentationFixtures.snapshot(), audioIcon: nil)
        inputs.sources.hardwareMetrics.samples = [
            .cpuUsage: sample(42, unit: .percent),
            .gpuUsage: sample(37, unit: .percent),
        ]

        let descriptor = resolvedDescriptor(configuration: configuration, inputs: inputs)
        let rows = descriptor.sections.first { $0.region == .top }?.rows

        XCTAssertEqual(rows?.map(\.id), ["ring.primary", "ring.secondary"])
        XCTAssertEqual(rows?.map(\.value), ["42%", "37%"])
    }

    func testDuplicateHardwareMetricAppearsOnlyOnce() {
        var configuration = IconConfigurationV1.classic
        configuration.composition.outerRing.primary = .hardwareMonitor
        configuration.behaviors.hardwareRing.primaryMetric = .cpuUsage
        configuration.behaviors.hardwareRing.topContent = .value(.cpuUsage)
        var inputs = IconPresentationInputs(snapshot: PresentationFixtures.snapshot(), audioIcon: nil)
        inputs.sources.hardwareMetrics.samples = [.cpuUsage: sample(42, unit: .percent)]

        let descriptor = resolvedDescriptor(configuration: configuration, inputs: inputs)
        let rows = descriptor.sections.first { $0.region == .top }?.rows

        XCTAssertEqual(rows?.map(\.id), ["ring.primary"])
    }

    func testAirPodsDualRingListsLeftAndRightBudReadings() {
        var configuration = IconConfigurationV1.classic
        configuration.composition.outerRing.primary = .airPodsBattery
        configuration.behaviors.airPodsRing = .dual
        var inputs = IconPresentationInputs(snapshot: PresentationFixtures.snapshot(), audioIcon: nil)
        inputs.sources.airPodsBattery = AirPodsBatteryIconSnapshot(
            deviceAddress: "AA:BB:CC:DD:EE:FF",
            model: .airPodsPro,
            main: nil,
            left: 81,
            right: 83,
            caseLevel: 90,
            observedAt: now
        )
        inputs.sources.availability[RingSource.airPodsBattery.rawValue] = .available

        let descriptor = resolvedDescriptor(configuration: configuration, inputs: inputs)
        let rows = descriptor.sections.first { $0.region == .top }?.rows

        XCTAssertEqual(rows?.map(\.id), ["ring.airpods.left", "ring.airpods.right"])
        XCTAssertEqual(rows?.map(\.value), ["81%", "83%"])
        XCTAssertEqual(rows?.map(\.titleKey), [.menuBarTooltipAirPodsLeft, .menuBarTooltipAirPodsRight])
    }

    func testClassicAutomaticSourcesShowBatteryAndNetworkInsteadOfLegacyPlaceholder() {
        let configuration = IconConfigurationV1.classic
        let inputs = IconPresentationInputs(snapshot: PresentationFixtures.snapshot(), audioIcon: nil)

        let descriptor = resolvedDescriptor(configuration: configuration, inputs: inputs)
        let ring = row("ring.battery", in: .top, descriptor: descriptor)
        let center = row("center", in: .center, descriptor: descriptor)

        XCTAssertEqual(ring?.titleKey, .settingsRingContentSystemBattery)
        XCTAssertEqual(ring?.value, "68%")
        XCTAssertNotNil(center?.titleKey)
        XCTAssertNotEqual(center?.titleKey, .iconDesignerSourceLegacy)
        XCTAssertNil(center?.customTitle)
    }

    func testGroupMemberFramesUseTheirOwnScaledHorizontalRanges() {
        let button = NSRect(x: 100, y: 800, width: 200, height: 24)
        let size = NSSize(width: 100, height: 20)
        let local = StatusIconGeometry.contentFrame(
            in: NSRect(origin: .zero, size: button.size),
            contentSize: size
        )
        let scale = local.width / size.width

        let first = MenuBarIconTooltipTarget.groupMemberFrame(
            buttonFrame: button,
            contentFrame: nil,
            compositionSize: size,
            range: 0..<40
        )
        let second = MenuBarIconTooltipTarget.groupMemberFrame(
            buttonFrame: button,
            contentFrame: nil,
            compositionSize: size,
            range: 50..<70
        )

        XCTAssertEqual(first.minX, 100 + local.minX, accuracy: 1)
        XCTAssertEqual(first.width, 40 * scale, accuracy: 1)
        XCTAssertEqual(second.minX, 100 + local.minX + 50 * scale, accuracy: 1)
        XCTAssertEqual(second.width, 20 * scale, accuracy: 1)
        XCTAssertGreaterThan(second.minX, first.maxX)
    }

    func testHoverStateWaitsOnceThenUpdatesRegionsWithoutAnotherDelay() {
        var state = MenuBarIconTooltipHoverState()
        let top = MenuBarIconTooltipHoverState.Identity(kind: .mainItem, region: .top)
        let center = MenuBarIconTooltipHoverState.Identity(kind: .mainItem, region: .center)
        let other = MenuBarIconTooltipHoverState.Identity(kind: .instance(UUID()), region: .top)

        XCTAssertEqual(state.update(to: top), .schedule)
        XCTAssertEqual(state.update(to: top), .none)
        state.didShow()
        XCTAssertEqual(state.update(to: center), .show)
        XCTAssertEqual(state.update(to: other), .schedule)
        XCTAssertFalse(state.isVisible)
        XCTAssertEqual(state.update(to: nil), .hide)
        XCTAssertNil(state.current)
    }

    func testPanelPresentationTakesPriorityOverTooltip() {
        XCTAssertTrue(MenuBarIconTooltipHoverState.allowsTooltip(
            settingEnabled: true, panelHoverEnabled: false, panelShown: false
        ))
        XCTAssertFalse(MenuBarIconTooltipHoverState.allowsTooltip(
            settingEnabled: true, panelHoverEnabled: true, panelShown: false
        ))
        XCTAssertFalse(MenuBarIconTooltipHoverState.allowsTooltip(
            settingEnabled: true, panelHoverEnabled: false, panelShown: true
        ))
        XCTAssertFalse(MenuBarIconTooltipHoverState.allowsTooltip(
            settingEnabled: false, panelHoverEnabled: false, panelShown: false
        ))
    }

    func testTooltipGenerationDoesNotAlterTheSharedMenuBarAndDockScene() {
        let configuration = IconConfigurationV1.classic
        let inputs = IconPresentationInputs(snapshot: PresentationFixtures.snapshot(), audioIcon: nil)
        let resolution = IconCompositionResolver.resolve(
            inputs: IconResolutionInputs(system: inputs, sources: inputs.sources),
            configuration: configuration,
            now: now
        )
        let originalScene = resolution.scene

        let descriptor = MenuBarIconTooltipBuilder.resolved(
            configuration: configuration,
            inputs: inputs,
            resolution: resolution,
            now: now,
            registry: BuiltinIconPlugins.makeRegistry()
        )
        let mapping = IconSceneMapping(scene: resolution.scene, menuBarTooltip: descriptor)

        XCTAssertEqual(resolution.scene, originalScene)
        XCTAssertEqual(mapping.scene, originalScene)
    }

    func testCompactWidthHugsShortContentAndCapsLongContent() throws {
        let suite = "MenuBarIconTooltipTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["zh-Hans"])
        let short = MenuBarIconTooltipDescriptor(sections: [section(.center, "CPU")])
        let long = MenuBarIconTooltipDescriptor(sections: [
            MenuBarIconTooltipSection(
                region: .center,
                titleKey: .menuBarTooltipContent,
                rows: [MenuBarIconTooltipRow(
                    id: "long",
                    customTitle: String(repeating: "很长的菜单栏图标说明", count: 12),
                    value: "100%"
                )]
            ),
        ])

        XCTAssertEqual(MenuBarIconTooltipLayout.width(for: short, localization: localization), 140)
        XCTAssertEqual(MenuBarIconTooltipLayout.width(for: long, localization: localization), 220)
    }

    func testTooltipKeepsGlassOpacityAndTintButUsesUnifiedLayout() {
        let appearance = LiquidGlassAppearance(
            translucency: 85,
            usesAccentTint: true,
            layout: .floatingCards
        )

        let tooltip = MenuBarIconTooltipController.unifiedAppearance(appearance)

        XCTAssertEqual(tooltip.translucency, 85)
        XCTAssertTrue(tooltip.usesAccentTint)
        XCTAssertEqual(tooltip.layout, .unified)
        XCTAssertEqual(tooltip.resolvedRenderSpec(), appearance.resolvedRenderSpec())
    }

    func testTooltipPanelKeepsActiveGlassWithoutTakingKeyboardFocus() {
        let panel = MenuBarIconTooltipPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertEqual(panel.value(forKey: "_hasActiveAppearanceIgnoringKeyFocus") as? Bool, true)
    }

    private func section(
        _ region: MenuBarIconTooltipRegion,
        _ id: String
    ) -> MenuBarIconTooltipSection {
        MenuBarIconTooltipSection(
            region: region,
            titleKey: .menuBarTooltipContent,
            rows: [MenuBarIconTooltipRow(id: id, customTitle: id)]
        )
    }

    private func sample(_ value: Double, unit: HardwareMetricUnit) -> HardwareMetricSample {
        HardwareMetricSample(
            value: value,
            unit: unit,
            sampledAt: now,
            source: .mach,
            availability: .measured
        )
    }

    private func resolvedDescriptor(
        configuration: IconConfigurationV1,
        inputs: IconPresentationInputs
    ) -> MenuBarIconTooltipDescriptor {
        let resolution = IconCompositionResolver.resolve(
            inputs: IconResolutionInputs(system: inputs, sources: inputs.sources),
            configuration: configuration,
            now: now
        )
        return MenuBarIconTooltipBuilder.resolved(
            configuration: configuration,
            inputs: inputs,
            resolution: resolution,
            now: now,
            registry: BuiltinIconPlugins.makeRegistry()
        )
    }

    private func row(
        _ id: String,
        in region: MenuBarIconTooltipRegion,
        descriptor: MenuBarIconTooltipDescriptor
    ) -> MenuBarIconTooltipRow? {
        descriptor.sections.first { $0.region == region }?.rows.first { $0.id == id }
    }
}
