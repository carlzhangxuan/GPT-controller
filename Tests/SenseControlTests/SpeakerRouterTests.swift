import AppKit
import CoreAudio
import XCTest

@testable import SenseControl

@MainActor
final class SpeakerRouterTests: XCTestCase {
    private let mac = OutputDevice(id: 1, uid: "internal", name: "Mac speakers")
    private let usb = OutputDevice(id: 2, uid: "usb", name: "USB DAC")
    private let pad = OutputDevice(id: 3, uid: "pad", name: "DualSense", isController: true)
    private lazy var outputs = [mac, usb, pad]
    private lazy var selected: AudioDeviceID? = mac.id
    private var writes: [OutputDevice] = []
    private var accept = true

    private func preferences() throws -> UserDefaults {
        let suite = "SpeakerRouterTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func router(_ defaults: UserDefaults) -> SpeakerRouter {
        SpeakerRouter(defaults: defaults, devices: { self.outputs }, current: { self.selected }) { device in
            self.writes.append(device)
            guard self.accept else { return false }
            self.selected = device.id
            return true
        }
    }

    func testExistingInstallLeavesMacOutputAloneAcrossAllProfiles() throws {
        let route = router(try preferences())
        XCTAssertEqual(route.choice(for: nil), .system)
        for profile in ApplicationProfile.allCases {
            XCTAssertEqual(route.choice(for: profile), .global)
            route.activate(ControlSelection(profile))
            XCTAssertEqual(route.current, mac)
        }
        route.activate(.off)
        XCTAssertTrue(writes.isEmpty)
    }

    func testSpeakerRowTracksLiveOutputWithoutChangingSavedChoice() throws {
        let route = router(try preferences())
        route.activate(.chatGPT)
        route.choose(.device(usb.speakerID), for: nil)
        XCTAssertEqual(route.outputName, "USB DAC")
        selected = pad.id
        route.refresh()
        XCTAssertEqual(route.outputName, "DualSense · USB")
        XCTAssertEqual(route.choice(for: .chatGPT), .global)
        XCTAssertEqual(route.effectiveChoice(for: .chatGPT), .device(usb.speakerID))
        XCTAssertEqual(writes, [usb])
    }

    func testOutputsWithoutADefaultRemainSelectableUntilAllDisconnect() throws {
        let route = router(try preferences())
        selected = nil
        route.refresh()
        XCTAssertEqual(route.outputName, "Choose an output")
        outputs = []
        route.refresh()
        XCTAssertNil(route.outputName)
        XCTAssertTrue(writes.isEmpty)
    }

    func testIndependentOverridesSurviveRestartAndFollowTheUIDInsteadOfTheDeviceID() throws {
        let defaults = try preferences()
        let original = router(defaults)
        original.activate(.off)
        original.choose(.device(usb.speakerID), for: nil)
        original.choose(.device(pad.speakerID), for: .appleMusic)
        original.choose(.system, for: .googleMeet)
        XCTAssertTrue(writes.isEmpty)

        let reconnected = OutputDevice(id: 42, uid: pad.uid, name: "New controller label")
        outputs = [reconnected, mac, usb]
        let route = router(defaults)
        route.activate(.voiceInput)
        XCTAssertEqual(selected, usb.id)
        route.activate(.appleMusic)
        XCTAssertEqual(selected, reconnected.id)
        route.activate(.googleMeet)
        XCTAssertEqual(selected, mac.id)
        route.activate(.chatGPT)
        XCTAssertEqual(selected, usb.id)
        route.activate(.off)
        XCTAssertEqual(selected, mac.id)
    }

    func testProfileMasksGlobalEditsUntilInheritanceResumes() throws {
        let route = router(try preferences())
        route.activate(.googleMeet)
        route.choose(.device(pad.speakerID), for: .googleMeet)
        route.choose(.device(usb.speakerID), for: nil)
        XCTAssertEqual(writes, [pad])
        route.choose(.global, for: .googleMeet)
        XCTAssertEqual(selected, usb.id)
        route.choose(.system, for: .googleMeet)
        XCTAssertEqual(selected, mac.id)
        XCTAssertEqual(route.choice(for: nil), .device(usb.speakerID))
    }

    func testOffRestoresOriginalAndDefersNewChoicesUntilResume() throws {
        let route = router(try preferences())
        route.activate(.appleMusic)
        route.choose(.device(usb.speakerID), for: nil)
        route.choose(.device(pad.speakerID), for: .appleMusic)
        route.activate(.off)
        XCTAssertEqual(writes, [usb, pad, mac])
        route.choose(.device(pad.speakerID), for: nil)
        XCTAssertEqual(selected, mac.id)
        route.activate(.voiceInput)
        XCTAssertEqual(selected, pad.id)
    }

    func testExternalSwitchSurvivesRefreshAndOff() throws {
        let route = router(try preferences())
        route.activate(.chatGPT)
        route.choose(.device(usb.speakerID), for: nil)
        selected = pad.id
        route.refresh()
        XCTAssertEqual(route.current, pad)
        route.activate(.off)
        XCTAssertEqual(writes, [usb])
        XCTAssertEqual(selected, pad.id)
    }

    func testSwitchingBackManuallyReleasesTheAutomaticRestore() throws {
        let route = router(try preferences())
        route.activate(.voiceInput)
        route.choose(.device(usb.speakerID), for: nil)
        selected = pad.id
        route.refresh()
        selected = usb.id
        route.refresh()
        route.activate(.off)
        XCTAssertEqual(writes, [usb])
        XCTAssertEqual(selected, usb.id)
    }

    func testUnavailableMenuChoiceIsMarkedAndCannotBeReapplied() throws {
        let route = router(try preferences())
        route.activate(.googleMeet)
        route.choose(.device(usb.speakerID), for: nil)
        outputs = [mac, pad]
        selected = mac.id
        route.refresh()
        let saved = try XCTUnwrap(route.options(for: nil).first(where: \.selected))
        XCTAssertFalse(saved.available)
        route.choose(saved.choice, for: .googleMeet)
        XCTAssertEqual(route.choice(for: .googleMeet), .global)
        XCTAssertTrue(route.failed(for: .googleMeet))
        XCTAssertEqual(writes, [usb])
    }

    func testMenuBarSelectsOutputForCurrentProfileAndIgnoresStaleMenus() throws {
        _ = NSApplication.shared
        let route = router(try preferences())
        let service = Service(speakers: route, preferences: Preferences(), save: { _ in })
        let app = SenseControlApp(service: service)
        let menu = NSMenu()
        route.activate(.chatGPT)
        app.menuNeedsUpdate(menu)
        let choices = try XCTUnwrap(menu.item(withTitle: "Speaker · Mac speakers")?.submenu)
        XCTAssertEqual(choices.item(withTitle: "Use Global Setting")?.state, .on)
        let padIndex = try XCTUnwrap(choices.items.firstIndex { $0.title == "DualSense · USB" })
        choices.performActionForItem(at: padIndex)
        XCTAssertEqual(writes, [pad])
        XCTAssertEqual(route.choice(for: .chatGPT), .device(pad.speakerID))
        service.prefs.application = .appleMusic
        choices.performActionForItem(at: choices.indexOfItem(withTitle: "USB DAC"))
        XCTAssertEqual(writes, [pad])
        service.prefs.enabled = false
        app.menuNeedsUpdate(menu)
        XCTAssertFalse(menu.items.contains { $0.title.hasPrefix("Speaker ·") })
    }

    func testRepeatedDeviceNamesHaveDistinctLabelsAndStableTokens() throws {
        let second = OutputDevice(id: 88, uid: "unit-two", name: usb.name)
        outputs = [second, pad, usb]
        let route = router(try preferences())
        route.refresh()
        XCTAssertEqual(route.title(for: usb), "USB DAC (1)")
        XCTAssertEqual(route.title(for: second), "USB DAC (2)")
        XCTAssertNotEqual(usb.speakerID, second.speakerID)
        XCTAssertEqual(route.options(for: nil).filter(\.startsDevices).count, 1)
    }

    func testMissingDeviceNeverMatchesReusedIDOrDisplayName() throws {
        let route = router(try preferences())
        route.activate(.off)
        route.choose(.device(usb.speakerID), for: nil)
        outputs = [mac, OutputDevice(id: usb.id, uid: "replacement", name: usb.name)]
        route.activate(.voiceInput)
        XCTAssertTrue(writes.isEmpty)
        XCTAssertEqual(route.current, mac)
    }

    func testRejectedSwitchDoesNotClaimTheRoute() throws {
        let route = router(try preferences())
        route.activate(.chatGPT)
        accept = false
        route.choose(.device(pad.speakerID), for: .chatGPT)
        XCTAssertTrue(route.failed)
        XCTAssertEqual(route.choice(for: .chatGPT), .global)
        XCTAssertEqual(route.current, mac)
        route.activate(.off)
        XCTAssertEqual(writes, [pad])
    }
}
