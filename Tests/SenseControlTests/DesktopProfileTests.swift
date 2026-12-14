import AppKit
import ControllerCore
import XCTest

@testable import SenseControl

final class DesktopProfileTests: XCTestCase {
    private func isolatedDefaults() throws -> UserDefaults {
        let suite = "DesktopProfileTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func plan(_ prefs: Preferences, keyboard: Bool = true, mouse: Bool = true) -> DesktopPlan {
        DesktopPlan(prefs: prefs, keymap: ChatKeymap(), keyboardPresent: keyboard, mousePresent: mouse)
    }

    func testBoltAssignmentsUseAnIdentifiedMouseAndPreserveNativeFallback() {
        var p = Preferences()
        let bolt = DesktopHID(id: "usb:046d:c548:00000001:2", name: "MX Master 4", transport: "Logi Bolt", isReceiver: false)
        let bluetooth = DesktopHID(id: "bluetooth:046d:0000:00000002", name: "MX Master 4", transport: "Bluetooth", isReceiver: false)
        func mapping(_ mice: [DesktopHID]) -> DesktopPlan {
            DesktopPlan(prefs: p, keymap: ChatKeymap(), keyboardPresent: false, mousePresent: !mice.isEmpty, mice: mice)
        }
        XCTAssertTrue(mapping([bolt]).empty)
        p.assign(.talk, to: .mouse(3))
        p.assign(.send, to: .mouse(5))
        XCTAssertEqual(mapping([bolt]).direct, [3, 5])
        XCTAssertEqual(mapping([bolt]).mouse, [3])
        XCTAssertEqual(DesktopTrigger.mouse(5).id, "mouse.mx4.haptic")
        XCTAssertEqual(mapping([bluetooth]).mouse, [3])
        XCTAssertTrue(mapping([bluetooth]).direct.isEmpty)
        XCTAssertEqual(mapping([bolt, bluetooth]).direct, [5])
        XCTAssertTrue(mapping([bolt, bolt]).direct.isEmpty)
        XCTAssertTrue(mapping([]).empty)
        p.controlSelection = .off
        XCTAssertTrue(mapping([bolt]).empty)
    }

    func testFirstLaunchUsesGeneralButAStoredPreProfileConfigurationKeepsChatGPT() throws {
        let defaults = try isolatedDefaults()
        let fresh = Preferences.load(from: defaults)
        XCTAssertEqual(fresh.application, .voiceInput)
        XCTAssertNil(fresh.activeDesktopBindings)
        XCTAssertTrue(plan(fresh).empty)

        var legacy = Preferences()
        legacy[.square] = .undo
        let data = try JSONEncoder().encode(legacy)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("selectedApplication"))
        defaults.set(data, forKey: Preferences.storeKey)
        let loaded = Preferences.load(from: defaults)
        XCTAssertEqual(loaded.application, .chatGPT)
        XCTAssertEqual(loaded[.square], .undo)
    }

    func testUpgradeWhileUsingMeetKeepsOriginalDesktopBindingsInChatGPTOnly() throws {
        let defaults = try isolatedDefaults()
        var old = Preferences()
        old.desktopBindings = ["key.0": .talk, "mouse.3": .send]
        old.application = .googleMeet
        defaults.set(try JSONEncoder().encode(old), forKey: Preferences.storeKey)
        var p = Preferences.load(from: defaults)
        XCTAssertEqual(p.application, .googleMeet)
        XCTAssertTrue(plan(p).empty)
        p.application = .voiceInput
        XCTAssertTrue(plan(p).empty)
        p.application = .chatGPT
        XCTAssertEqual(p.desktopAction(.key(0)), .talk)
        XCTAssertEqual(p.desktopAction(.mouse(3)), .send)
    }

    func testSharedPhysicalInputsRestoreIndependentlyByDeviceAndProfile() throws {
        let defaults = try isolatedDefaults()
        var p = Preferences()
        let bindings: [(ApplicationProfile, PadAction, PadAction)] = [
            (.chatGPT, .steer, .talk), (.googleMeet, .meetJoin, .meetHoldMic), (.voiceInput, .talk, .up),
        ]
        for (profile, key, mouse) in bindings {
            p.application = profile
            let controller = try p.exportActiveProfile()
            p.assign(key, to: .key(0))
            p.assign(mouse, to: .mouse(3))
            XCTAssertEqual(try p.exportActiveProfile(), controller)
        }
        defaults.set(try JSONEncoder().encode(p), forKey: Preferences.storeKey)
        p = Preferences.load(from: defaults)
        XCTAssertEqual(p.application, .voiceInput)
        for (profile, key, mouse) in bindings {
            p.application = profile
            XCTAssertEqual(p.action(for: .desktop(.key(0))), key)
            XCTAssertEqual(p.action(for: .desktop(.mouse(3))), mouse)
            XCTAssertEqual(p.action(for: .pad(.r2)), p[.r2])
        }

        p.restoreDesktop(mouse: true)
        XCTAssertEqual(p.desktopAction(.key(0)), .talk)
        XCTAssertEqual(p.desktopAction(.mouse(3)), .none)
        p.application = .googleMeet
        p.restoreDesktop(mouse: false)
        XCTAssertEqual(p.desktopAction(.key(0)), .none)
        XCTAssertEqual(p.desktopAction(.mouse(3)), .meetHoldMic)
        p.assign(.none, to: .mouse(3))
        XCTAssertNil(p.activeDesktopBindings)
        p.application = .chatGPT
        XCTAssertEqual(p.desktopAction(.key(0)), .steer)
        XCTAssertEqual(p.desktopAction(.mouse(3)), .talk)
    }

    func testActionsAndStoredBindingsRejectForeignCommands() {
        var p = Preferences()
        for profile in [ApplicationProfile.googleMeet, .voiceInput] {
            p.application = profile
            XCTAssertEqual(profile.desktopActions, profile.actions)
            for action in profile.desktopActions {
                p.assign(action, to: .key(0))
                XCTAssertEqual(p.desktopAction(.key(0)), action)
            }
            let previous = p.desktopAction(.key(0))
            let foreign: PadAction = profile == .googleMeet ? .send : .meetJoin
            p.assign(foreign, to: .key(0))
            XCTAssertEqual(p.desktopAction(.key(0)), previous)
            p.activeDesktopBindings = ["key.0": foreign, "mouse.2": .steer, "mouse.0": previous]
            XCTAssertTrue(plan(p).empty)
        }
    }

    func testMeetAndGeneralOnlyRegisterAttachedDevicesAndIgnoreChatGPTConflicts() {
        var p = Preferences()
        p.setShortcut(Shortcut(accelerator: "Ctrl+Option+A"), for: .talk)
        for profile in [ApplicationProfile.googleMeet, .voiceInput] {
            p.application = profile
            p.assign(profile == .googleMeet ? .meetCamera : .send, to: .key(0))
            p.assign(profile == .googleMeet ? .meetHoldCamera : .talk, to: .mouse(2))
            XCTAssertEqual(plan(p).keys, [0])
            XCTAssertEqual(plan(p).mouse, [2])
            XCTAssertTrue(plan(p).conflicts.isEmpty)
            XCTAssertTrue(plan(p, keyboard: false).keys.isEmpty)
            XCTAssertTrue(plan(p, mouse: false).mouse.isEmpty)
        }
    }

    private func target(_ p: Preferences, _ bundle: String?, pid: pid_t = 17, link: MeetLink = MeetLink(),
        secure: Bool = false, editable: Bool = false) -> DesktopTarget? {
        DesktopTarget.resolve(prefs: p, pid: pid, bundle: bundle, ownPID: 9, link: link,
            secure: secure, editable: editable)
    }

    func testGeneralRequiresAnEditableNonsecureTargetAndAnActiveMapping() {
        var p = Preferences()
        p.application = .voiceInput
        let terminal = "com.apple.Terminal"
        XCTAssertNil(target(p, terminal, editable: true))
        p.assign(.talk, to: .mouse(2))
        XCTAssertEqual(target(p, terminal, editable: true), DesktopTarget(profile: .voiceInput, pid: 17, room: nil))
        XCTAssertNil(target(p, terminal))
        XCTAssertNil(target(p, terminal, secure: true, editable: true))
        XCTAssertNil(target(p, terminal, pid: 9, editable: true))
        XCTAssertNil(target(p, terminal, pid: 0, editable: true))
        p.enabled = false
        XCTAssertNil(target(p, terminal, editable: true))
    }

    func testDesktopTargetChangesWithProfileEvenInTheSameChatGPTProcess() {
        var p = Preferences()
        let bundle = p.profile.primaryBundle
        p.allowBoth = false
        p.assign(.talk, to: .mouse(2))
        let chat = target(p, bundle)
        XCTAssertEqual(chat, DesktopTarget(profile: .chatGPT, pid: 17, room: nil))
        XCTAssertNil(target(p, p.profile.classicBundle))
        XCTAssertNil(target(p, ChromeMeet.bundle))
        XCTAssertNil(target(p, bundle, secure: true))
        p.application = .voiceInput
        XCTAssertNil(target(p, bundle, editable: true))
        p.assign(.talk, to: .mouse(2))
        let general = target(p, bundle, editable: true)
        XCTAssertNotNil(general)
        XCTAssertNotEqual(chat, general)
    }

    func testMeetRequiresTheVerifiedCurrentChromeRoomAndRebindsOnlyAfterConfirmation() {
        var p = Preferences()
        p.application = .googleMeet
        p.assign(.meetJoin, to: .key(0))
        func tab(_ url: String) -> MeetTabIdentity {
            MeetTabIdentity(pid: 17, window: AXUIElementCreateSystemWide(),
                document: AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier), url: URL(string: url)!)
        }
        let room = tab("https://meet.google.com/abc-defg-hij")
        let second = tab("https://meet.google.com/xyz-abcd-efg")
        let chrome = ChromeMeet.bundle
        var link = MeetLink()
        XCTAssertNil(target(p, chrome, link: link))
        link.received(.init(identity: room, stage: .unavailable))
        XCTAssertNil(target(p, chrome, link: link))
        let original = DesktopTarget(profile: .googleMeet, pid: 17, room: room)
        for stage in [MeetReadiness.Stage.preview, .captionsOff, .captionsUnknown, .ready] {
            link.received(.init(identity: room, stage: stage))
            XCTAssertEqual(target(p, chrome, link: link), original)
        }
        XCTAssertNil(target(p, "com.apple.Safari", link: link))
        XCTAssertNil(target(p, chrome, pid: 18, link: link))
        XCTAssertNil(target(p, chrome, link: link, secure: true))
        link.received(.init(identity: second, stage: .ready))
        XCTAssertNil(target(p, chrome, link: link))
        XCTAssertTrue(link.useSelected(second))
        XCTAssertEqual(target(p, chrome, link: link), DesktopTarget(profile: .googleMeet, pid: 17, room: second))
        link.lost("Tab closed")
        XCTAssertNil(target(p, chrome, link: link))
        link = MeetLink()
        link.received(.init(identity: tab("https://example.org/abc-defg-hij"), stage: .ready))
        XCTAssertNil(target(p, chrome, link: link))
    }
}
