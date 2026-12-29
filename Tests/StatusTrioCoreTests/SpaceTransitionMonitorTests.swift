import AppKit
import SwiftUI
import XCTest
@testable import StatusTrioCore

@MainActor
final class SpaceTransitionMonitorTests: XCTestCase {
    private final class StubSpaceAnimationAccess: SpaceAnimationAccessing {
        var isAvailable: Bool
        var states: [String: DisplaySpaceState]
        var dockWindowCount: Int?
        private(set) var refreshCount = 0

        init(
            isAvailable: Bool = true,
            states: [String: DisplaySpaceState] = [:],
            dockWindowCount: Int? = 3
        ) {
            self.isAvailable = isAvailable
            self.states = states
            self.dockWindowCount = dockWindowCount
        }

        func refreshDisplays() {
            refreshCount += 1
        }

        func readSnapshot() -> SpaceTransitionSnapshot {
            SpaceTransitionSnapshot(displays: states, dockWindowCount: dockWindowCount)
        }
    }

    private final class SpySpaceTransitionMonitor: SpaceTransitionMonitoring {
        private(set) var startCount = 0
        private(set) var stopCount = 0
        private(set) var refreshCount = 0
        private var callback: (@MainActor () -> Void)?

        var isActive: Bool { callback != nil }

        func start(onTransitionBegin: @escaping @MainActor () -> Void) {
            startCount += 1
            callback = onTransitionBegin
        }

        func refreshDisplays() {
            refreshCount += 1
        }

        func stop() {
            stopCount += 1
            callback = nil
        }

        func simulateTransitionBegin() {
            let pending = callback
            callback = nil
            pending?()
        }
    }

    private struct FixedContent: View {
        var body: some View {
            Color.clear.frame(width: 240, height: 120)
        }
    }

    func testMonitorFiresImmediatelyWhenAnyDisplayBeginsAnimating() {
        let access = StubSpaceAnimationAccess(states: [
            "display-a": DisplaySpaceState(spaceID: 8, isAnimating: false),
            "display-b": DisplaySpaceState(spaceID: 11, isAnimating: false),
        ])
        let monitor = SpaceTransitionMonitor(access: access, pollInterval: .seconds(60))
        defer { monitor.stop() }

        var firedCount = 0
        monitor.start { firedCount += 1 }
        XCTAssertTrue(monitor.isRunning)
        XCTAssertEqual(access.refreshCount, 1)

        monitor.pollOnce()
        XCTAssertEqual(firedCount, 0)
        XCTAssertTrue(monitor.isRunning)

        access.states["display-b"] = DisplaySpaceState(spaceID: 11, isAnimating: true)
        monitor.pollOnce()
        XCTAssertEqual(firedCount, 1)
        XCTAssertFalse(monitor.isRunning)

        monitor.pollOnce()
        XCTAssertEqual(firedCount, 1)
    }

    func testMonitorFiresWhenCurrentSpaceChangesWithoutAnimation() {
        let access = StubSpaceAnimationAccess(states: [
            "display-a": DisplaySpaceState(spaceID: 8, isAnimating: false),
        ])
        let monitor = SpaceTransitionMonitor(access: access, pollInterval: .seconds(60))
        defer { monitor.stop() }

        var firedCount = 0
        monitor.start { firedCount += 1 }

        access.states["display-a"] = DisplaySpaceState(spaceID: 9, isAnimating: false)
        monitor.pollOnce()
        XCTAssertEqual(firedCount, 1)
        XCTAssertFalse(monitor.isRunning)
    }

    func testMonitorIgnoresDisplayAlreadyAnimatingAtStartUntilNextTransition() {
        let access = StubSpaceAnimationAccess(states: [
            "display-a": DisplaySpaceState(spaceID: 8, isAnimating: false),
            "display-b": DisplaySpaceState(spaceID: 11, isAnimating: true),
        ])
        let monitor = SpaceTransitionMonitor(access: access, pollInterval: .seconds(60))
        defer { monitor.stop() }

        var firedCount = 0
        monitor.start { firedCount += 1 }

        monitor.pollOnce()
        XCTAssertEqual(firedCount, 0)

        access.states["display-b"] = DisplaySpaceState(spaceID: 11, isAnimating: false)
        monitor.pollOnce()
        XCTAssertEqual(firedCount, 0)

        access.states["display-b"] = DisplaySpaceState(spaceID: 11, isAnimating: true)
        monitor.pollOnce()
        XCTAssertEqual(firedCount, 1)
    }

    func testMonitorIgnoresNewlyConnectedIdleDisplay() {
        let access = StubSpaceAnimationAccess(states: [
            "display-a": DisplaySpaceState(spaceID: 8, isAnimating: false),
        ])
        let monitor = SpaceTransitionMonitor(access: access, pollInterval: .seconds(60))
        defer { monitor.stop() }

        var firedCount = 0
        monitor.start { firedCount += 1 }

        access.states["display-c"] = DisplaySpaceState(spaceID: 21, isAnimating: false)
        monitor.pollOnce()
        XCTAssertEqual(firedCount, 0)
        XCTAssertTrue(monitor.isRunning)
    }

    func testMonitorStaysInertWhenAccessIsUnavailable() {
        let access = StubSpaceAnimationAccess(isAvailable: false)
        let monitor = SpaceTransitionMonitor(access: access, pollInterval: .seconds(60))

        var firedCount = 0
        monitor.start { firedCount += 1 }
        XCTAssertFalse(monitor.isRunning)
        XCTAssertEqual(access.refreshCount, 0)
        XCTAssertEqual(firedCount, 0)
    }

    func testMonitorFiresImmediatelyOnDockSpaceTransitionWindowBurst() {
        let access = StubSpaceAnimationAccess(
            states: ["display-a": DisplaySpaceState(spaceID: 8, isAnimating: false)],
            dockWindowCount: 3
        )
        let monitor = SpaceTransitionMonitor(access: access, pollInterval: .seconds(60))
        defer { monitor.stop() }

        var firedCount = 0
        monitor.start { firedCount += 1 }

        // Small Dock UI changes (e.g. hover tooltip) must not dismiss the panel.
        access.dockWindowCount = 5
        monitor.pollOnce()
        XCTAssertEqual(firedCount, 0)
        XCTAssertTrue(monitor.isRunning)

        // A Space swipe creates 4+ transition windows on Dock immediately at frame 0.
        access.dockWindowCount = 11
        monitor.pollOnce()
        XCTAssertEqual(firedCount, 1)
        XCTAssertFalse(monitor.isRunning)
    }

    func testMonitorTracksLowerDockBaselineAfterOpeningMidTransition() {
        let access = StubSpaceAnimationAccess(
            states: ["display-a": DisplaySpaceState(spaceID: 8, isAnimating: false)],
            dockWindowCount: 11
        )
        let monitor = SpaceTransitionMonitor(access: access, pollInterval: .seconds(60))
        defer { monitor.stop() }

        var firedCount = 0
        monitor.start { firedCount += 1 }

        monitor.pollOnce()
        XCTAssertEqual(firedCount, 0)

        // Previous transition finishes and Dock drops back to its idle window count.
        access.dockWindowCount = 3
        monitor.pollOnce()
        XCTAssertEqual(firedCount, 0)

        // Next Space swipe starts from the lowered idle baseline.
        access.dockWindowCount = 11
        monitor.pollOnce()
        XCTAssertEqual(firedCount, 1)
    }

    func testPanelDismissesOnSpaceTransitionBeginAndStopsMonitorOnClose() {
        let anchorWindow = NSWindow(
            contentRect: NSRect(x: 100, y: 800, width: 40, height: 24),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        let anchorView = NSView(frame: NSRect(x: 0, y: 0, width: 40, height: 24))
        anchorWindow.contentView = anchorView

        let spy = SpySpaceTransitionMonitor()
        let panel = AnchoredStatusPanel(spaceTransitionMonitor: spy)
        panel.disablesDismissOnResignForTesting = true
        panel.avoidsOrderFrontRegardlessForTesting = true
        panel.disablesKeyWindowForTesting = true
        panel.installContent(
            StatusPanelHostingController(rootView: FixedContent()),
            backgroundStyle: .solid
        )
        panel.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .maxY, revealStyle: .none)
        defer { panel.performClose(nil) }

        XCTAssertTrue(panel.isShown)
        XCTAssertEqual(spy.startCount, 1)
        XCTAssertTrue(spy.isActive)

        let stopCountBeforeDismiss = spy.stopCount
        spy.simulateTransitionBegin()

        XCTAssertFalse(panel.isShown)
        XCTAssertFalse(spy.isActive)
        XCTAssertGreaterThan(spy.stopCount, stopCountBeforeDismiss)
    }

    func testPanelSkipsSpaceTransitionMonitorWhenSpaceDismissDisabledForTesting() {
        let anchorWindow = NSWindow(
            contentRect: NSRect(x: 100, y: 800, width: 40, height: 24),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        let anchorView = NSView(frame: NSRect(x: 0, y: 0, width: 40, height: 24))
        anchorWindow.contentView = anchorView

        let spy = SpySpaceTransitionMonitor()
        let panel = AnchoredStatusPanel(spaceTransitionMonitor: spy)
        panel.disablesDismissOnSpaceChangeForTesting = true
        panel.avoidsOrderFrontRegardlessForTesting = true
        panel.disablesKeyWindowForTesting = true
        panel.installContent(
            StatusPanelHostingController(rootView: FixedContent()),
            backgroundStyle: .solid
        )
        panel.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .maxY, revealStyle: .none)
        defer { panel.performClose(nil) }

        XCTAssertTrue(panel.isShown)
        XCTAssertEqual(spy.startCount, 0)
        XCTAssertFalse(spy.isActive)
    }

    func testDetailPanelDoesNotStartSpaceTransitionMonitorIndependently() {
        let spy = SpySpaceTransitionMonitor()
        let panel = AnchoredStatusPanel(spaceTransitionMonitor: spy)
        panel.avoidsOrderFrontRegardlessForTesting = true
        panel.disablesKeyWindowForTesting = true
        panel.installContent(
            StatusPanelHostingController(rootView: FixedContent()),
            backgroundStyle: .solid
        )
        let placement = StatusPanelDetailPlacement.Placement(
            side: .left,
            frame: NSRect(x: 120, y: 400, width: 320, height: 240),
            limitsToSummaryHeight: false
        )
        panel.showAsDetail(in: placement, revealingWithSummary: false)
        defer { panel.hideDetail() }

        XCTAssertTrue(panel.isShown)
        XCTAssertEqual(spy.startCount, 0)
        XCTAssertFalse(spy.isActive)
    }
}
