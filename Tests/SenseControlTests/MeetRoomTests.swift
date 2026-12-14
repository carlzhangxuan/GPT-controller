import ControllerCore
import XCTest

@testable import SenseControl

final class MeetRoomTests: XCTestCase {
    typealias Page = MeetRoom<Int>
    let mic = Page.Button(node: 1, kind: .micOn)
    let camera = Page.Button(node: 2, kind: .cameraOff)
    let join = Page.Button(node: 3, kind: .join)
    let room = "https://meet.google.com/abc-defg-hij?authuser=1"
    func page(_ buttons: [Page.Button], url: String? = nil, document: Int = 10) -> Page? {
        Page(document: document, url: URL(string: url ?? room)!, buttons: buttons)
    }

    func testOnlySecureMeetRoomUrlsQualify() {
        let controls = [mic, camera, join]
        XCTAssertNotNil(page(controls))
        for url in [
            "http://meet.google.com/abc-defg-hij", "https://meet.google.com.example.org/abc-defg-hij",
            "https://meet.google.com@example.org/abc-defg-hij", "https://user@meet.google.com/abc-defg-hij",
            "https://meet.google.com:8443/abc-defg-hij", "https://meet.google.com/",
            "https://meet.google.com/landing", "https://meet.google.com/abc-defg-hij/other",
            "https://example.org/?url=https://meet.google.com/abc-defg-hij",
        ] {
            XCTAssertNil(page(controls, url: url), url)
        }
    }

    func testNoHomepageOrConflictingTargets() {
        let leave = Page.Button(node: 4, kind: .leave)
        XCTAssertNil(page([join]))
        XCTAssertNil(page([mic, camera]))
        XCTAssertNil(page([mic, camera, leave, leave]))
        XCTAssertNil(page([mic, camera, join, leave]))
        XCTAssertNil(page([mic, join, .init(node: 5, kind: .request)]))
    }

    func testLiveCallHasAudioAndCameraButCannotJoinOrLeave() throws {
        let buttons = try ["音频设置", "开启麦克风", "开启摄像头", "退出通话"].enumerated().map {
            Page.Button(node: $0.offset, kind: try XCTUnwrap(MeetControl.identify($0.element)))
        }
        let call = try XCTUnwrap(page(buttons, url: room + "&pli=1"))
        XCTAssertEqual(call.stage, .call)
        XCTAssertEqual(call.summary, "In call · Mic off · Camera off")
        XCTAssertEqual(call.plan(.meetMic), .press(buttons[1]))
        XCTAssertEqual(call.plan(.meetCamera), .press(buttons[2]))
        XCTAssertEqual(call.plan(.meetCheck), .press(buttons[0]))
        guard case .blocked = call.plan(.meetJoin) else { return XCTFail("Unexpected join") }
        for action in PadAction.allCases {
            XCTAssertNotEqual(call.plan(action), .press(buttons[3]))
        }
    }

    func testLocalizedLeaveControlsOnlyIdentifyTheCall() throws {
        for label in ["Leave the call", "Leave this call (⌘ + ⇧ + Q)", "离开会议", "離開會議",
            "退出会议（Command + Shift + Q）", "退出會議", "退出通話", "结束通话", "結束通話"] {
            let kind = try XCTUnwrap(MeetControl.identify(label), label)
            XCTAssertEqual(kind, .leave)
            let marker = Page.Button(node: 4, kind: kind)
            let room = try XCTUnwrap(page([mic, camera, marker]))
            XCTAssertEqual(room.stage, .call)
            for action in PadAction.allCases { XCTAssertNotEqual(room.plan(action), .press(marker)) }
        }
        for other in ["Join now (⌘Q)", "立即加入（⌘⇧Q）", "Leave this call and join", "离开会议并加入"] {
            XCTAssertNil(MeetControl.identify(other), other)
        }
    }

    func testDeviceSelectorsAndTransferPreviewCannotMoveACall() throws {
        let buttons = try ["关闭麦克风", "关闭摄像头", "麦克风: USB Mic", "摄像头: USB Camera", "在此处切换"]
            .enumerated().map { Page.Button(node: $0.offset, kind: try XCTUnwrap(MeetControl.identify($0.element))) }
        let preview = try XCTUnwrap(page(buttons, url: room + "&pli=1"))
        XCTAssertEqual(preview.stage, .transfer)
        XCTAssertEqual(preview.plan(.meetCheck), .press(buttons[2]))
        XCTAssertEqual(preview.plan(.meetMic), .press(buttons[0]))
        XCTAssertEqual(preview.plan(.meetCamera), .press(buttons[1]))
        guard case .blocked = preview.plan(.meetJoin) else { return XCTFail("Unexpected transfer") }
        XCTAssertNil(page(buttons + [join]))
        XCTAssertEqual(MeetControl.identify("Microphone: Headset"), .audio)
        XCTAssertEqual(MeetControl.identify("マイク：外部"), .audio)
        XCTAssertNil(MeetControl.identify("Speaker: Microphone"))
        XCTAssertNil(MeetControl.identify("Camera: "))
    }

    func testPreviewWithDeviceSelectorsBeforeJoinLoads() throws {
        let audio = Page.Button(node: 8, kind: .audio)
        let video = Page.Button(node: 9, kind: .videoInput)
        let controls = [mic, camera, audio, video]
        XCTAssertNil(page([mic, camera, audio]))
        let loading = try XCTUnwrap(page(controls))
        XCTAssertEqual(loading.plan(.meetCamera), .press(camera))
        XCTAssertEqual(loading.plan(.meetCheck), .press(audio))
        guard case .blocked = loading.plan(.meetJoin) else { return XCTFail("No Join control") }
        let ready = try XCTUnwrap(page(controls + [join]))
        XCTAssertEqual(ready.plan(.meetJoin), .press(join))
        XCTAssertFalse(loading.stillTargets(ready, action: .meetJoin))
        XCTAssertTrue(loading.missingJoin)
        XCTAssertTrue(loading.canRefreshMissingJoin(from: ready))
        XCTAssertTrue(ready.stillTargets(ready, action: .meetJoin))
        XCTAssertFalse(ready.missingJoin)
    }

    func testRefreshIsLimitedToTheSamePreviewWithUnchangedDevices() throws {
        let controls = [mic, camera, Page.Button(node: 8, kind: .audio), Page.Button(node: 9, kind: .videoInput)]
        let before = try XCTUnwrap(page(controls))
        let ready = try XCTUnwrap(page(controls + [join]))
        var disabled = join
        disabled.enabled = false
        let unavailable = try XCTUnwrap(page(controls + [disabled]))
        XCTAssertFalse(unavailable.missingJoin)
        XCTAssertFalse(unavailable.canRefreshMissingJoin(from: ready))
        guard case .blocked = unavailable.plan(.meetJoin) else { return XCTFail("Disabled Join") }
        for changed in [
            page(controls + [join], document: 11),
            page(controls + [join], url: room + "&other=1"),
            page(controls + [.init(node: 4, kind: .transfer)]),
            page(controls + [.init(node: 4, kind: .leave)]),
            page([mic, .init(node: 2, kind: .cameraOn), join]),
            page([.init(node: 1, kind: .micOff), camera, join]),
            page([mic, camera, join, .init(node: 10, kind: .micOff)]),
        ] {
            XCTAssertFalse(before.canRefreshMissingJoin(from: try XCTUnwrap(changed)))
        }
    }

    func testCallAndPreviewCannotExchangeActionsOrAccounts() throws {
        let leave = Page.Button(node: 4, kind: .leave)
        let before = try XCTUnwrap(page([mic, camera, join]))
        let call = try XCTUnwrap(page([mic, camera, leave]))
        let other = try XCTUnwrap(page([mic, camera, leave], url: "https://meet.google.com/abc-defg-hij?authuser=2"))
        XCTAssertTrue(call.stillTargets(call, action: .meetMic))
        XCTAssertFalse(call.stillTargets(other, action: .meetMic))
        XCTAssertFalse(call.stillTargets(before, action: .meetMic))
        XCTAssertFalse(before.stillTargets(call, action: .meetCamera))
        XCTAssertFalse(before.stillTargets(call, action: .meetJoin))
        guard case .blocked = call.plan(.meetCheck) else { return XCTFail("Mic must stay unchanged") }
    }

    func testTogglesAndJoinUseExactControls() throws {
        let ask = Page.Button(node: 6, kind: .request)
        for target in [join, ask] {
            let preview = try XCTUnwrap(page([mic, camera, target]))
            XCTAssertEqual(preview.plan(.meetJoin), .press(target))
            XCTAssertEqual(preview.plan(.meetMic), .press(mic))
            XCTAssertEqual(preview.plan(.meetCamera), .press(camera))
            guard case .blocked = preview.plan(.send) else { return XCTFail("Unexpected ChatGPT action") }
        }
    }

    func testCheckMicUsesMeetControlsWithoutJoiningOrChangingMuteState() throws {
        let test = Page.Button(node: 4, kind: .check)
        let menu = Page.Button(node: 5, kind: .audio)
        let muted = Page.Button(node: 6, kind: .micOff)
        XCTAssertEqual(try XCTUnwrap(page([mic, join, test, menu])).plan(.meetCheck), .press(test))
        XCTAssertEqual(try XCTUnwrap(page([mic, join, menu])).plan(.meetCheck), .press(menu))
        XCTAssertEqual(try XCTUnwrap(page([mic, join])).plan(.meetCheck), .showMeter(mic))
        guard case .blocked = try XCTUnwrap(page([muted, join])).plan(.meetCheck)
        else { return XCTFail("Checking must not unmute the device") }
    }

    func testDisabledAndAmbiguousControlsDoNothing() throws {
        var disabled = join
        disabled.enabled = false
        let preview = try XCTUnwrap(page([mic, .init(node: 7, kind: .micOff), disabled]))
        for action in [PadAction.meetMic, .meetJoin, .meetCamera, .meetCheck] {
            guard case .blocked = preview.plan(action) else { return XCTFail(action.name) }
        }
    }

    func testHeldJoinCannotMoveToAnotherTabRoomOrButton() throws {
        let original = try XCTUnwrap(page([mic, join]))
        XCTAssertTrue(original.stillTargets(original, action: .meetJoin))
        for next in [
            page([mic, join], document: 11),
            page([mic, join], url: "https://meet.google.com/zzz-zzzz-zzz"),
            page([mic, .init(node: 23, kind: .join)]),
            page([mic, .init(node: 3, kind: .request)]),
            page([.init(node: 1, kind: .micOff), join]),
            page([mic, camera, join]),
        ] {
            XCTAssertFalse(original.stillTargets(try XCTUnwrap(next), action: .meetJoin))
        }
    }

    func testExactButtonNamesAndShortcutHints() {
        XCTAssertEqual(MeetControl.identify("Turn on microphone (⌘ + d)"), .micOff)
        XCTAssertEqual(MeetControl.identify("Turn off camera (⌘E)"), .cameraOn)
        XCTAssertEqual(MeetControl.identify("Mute microphone"), .micOn)
        XCTAssertEqual(MeetControl.identify("Test microphone"), .check)
        XCTAssertEqual(MeetControl.identify("Join now"), .join)
        XCTAssertEqual(MeetControl.identify("Ask to join"), .request)
        XCTAssertEqual(MeetControl.identify("今すぐ参加"), .join)
        XCTAssertEqual(MeetControl.identify("关闭摄像头"), .cameraOn)
        for other in [
            "Join", "Join by phone", "Join now as a companion", "Test speakers", "Request access",
            "Turn off microphone for everyone", "Leave and join now",
        ] {
            XCTAssertNil(MeetControl.identify(other))
        }
    }

    func testChineseAndEnglishJoinCaptionsAndAccessibleNames() throws {
        for label in [
            "立即加入", "立即\u{200B}加 入", "立即加入（⌘ + 回车）", "立即加入会议", "立即加入會議",
            "Join now", "JOIN\u{00A0}NOW", "Join\nnow (⌘ + Enter)", "Join meeting", "Join now ⏎",
        ] {
            XCTAssertEqual(MeetControl.identify(label), .join, label)
            XCTAssertEqual(MeetControl.buttonKind(names: [label], help: nil) {
                XCTFail("Named control should skip caption reads")
                return []
            }, .join)
            let kind = try XCTUnwrap(MeetControl.buttonKind(names: [" "], help: nil) { [label] })
            let ready = try XCTUnwrap(page([mic, camera, .init(node: 3, kind: kind)]))
            XCTAssertEqual(ready.plan(.meetJoin), .press(join))
            XCTAssertTrue(ready.summary.contains("Join ready"))
        }
        for label in ["申请加入", "要求加入會議", "请求加入会议", "Ask to join", "Request to join"] {
            XCTAssertEqual(MeetControl.buttonKind(names: [], help: nil) { [label] }, .request)
        }
    }

    func testExpandedPreviewSelectsOnlyPrimaryJoinWithBothDevicesOff() throws {
        for labels in [
            ["开启麦克风", "开启摄像头", "立即加入", "使用副屏模式", "展示", "加入会议并使用电话进行语音交流", "隐藏部分选项"],
            ["Turn on microphone", "Turn on camera", "Join now", "Use Companion mode", "Present",
             "Join and use a phone for audio", "Hide other options"],
        ] {
            let buttons = labels.enumerated().compactMap { index, caption -> Page.Button? in
                guard let kind = MeetControl.buttonKind(names: [caption], help: nil, fallback: { [] })
                else { return nil }
                return .init(node: index, kind: kind)
            }
            let preview = try XCTUnwrap(page(buttons))
            XCTAssertEqual(preview.summary, "Preview · Join ready · Mic off · Camera off")
            XCTAssertEqual(preview.plan(.meetJoin), .press(.init(node: 2, kind: .join)))
            XCTAssertEqual(buttons.map(\.kind), [.micOff, .cameraOff, .join])
        }
    }

    func testJoinCaptionsNeverOverrideConflictsOrAlternateWaysToJoin() {
        for label in ["在此处切换", "Switch here", "Leave call", "立即加入（使用配套模式）",
            "Join now by phone", "Join now as a companion", "Ask to join by phone", "离开并立即加入"] {
            XCTAssertFalse(MeetControl.buttonKind(names: [label], help: nil) { ["立即加入"] }?.isJoin == true)
            XCTAssertNil(MeetControl.buttonKind(names: [label], help: "Join now") { [] })
        }
        XCTAssertNil(MeetControl.buttonKind(names: [], help: "Switch here") { ["Join now"] })
        XCTAssertNil(MeetControl.buttonKind(names: [], help: nil) { ["Join now", "Ask to join"] })
        XCTAssertNil(MeetControl.buttonKind(names: [], help: nil) { ["立即加入", "通过电话加入"] })
        XCTAssertNil(MeetControl.buttonKind(names: [], help: "Join now") { [] })
        XCTAssertNil(MeetControl.buttonKind(names: [], help: nil) { ["Mute"] })
    }

    func testRepaintDuringHoldRequiresStableRoomActionAndMedia() throws {
        let bounds = CGRect(x: 400, y: 350, width: 140, height: 48)
        let first = Page.Button(node: 3, kind: .join, joinFrame: bounds)
        let next = Page.Button(node: 30, kind: .join, joinFrame: bounds)
        let old = try XCTUnwrap(page([mic, camera, first]))
        let repainted = try XCTUnwrap(page([
            .init(node: 20, kind: .cameraOff), next, .init(node: 10, kind: .micOn),
        ]))
        XCTAssertTrue(old.stillTargets(repainted, action: .meetJoin))
        XCTAssertEqual(repainted.plan(.meetJoin), .press(next))
        XCTAssertFalse(old.stillTargets(repainted, action: .meetMic))
        for unsafe in [
            page([mic, camera, next], document: 100),
            page([mic, camera, next], url: room + "&other=1"),
            page([mic, camera, .init(node: 30, kind: .join, enabled: false, joinFrame: bounds)]),
            page([mic, camera, .init(node: 30, kind: .join, joinFrame: bounds.offsetBy(dx: 10, dy: 0))]),
            page([mic, camera, .init(node: 30, kind: .request, joinFrame: bounds)]),
            page([mic, camera, .init(node: 30, kind: .transfer, joinFrame: bounds)]),
            page([mic, .init(node: 2, kind: .cameraOn), next]),
            page([mic, camera, .init(node: 10, kind: .micOn), next]),
        ] {
            XCTAssertFalse(old.stillTargets(try XCTUnwrap(unsafe), action: .meetJoin))
        }
    }

    func testOnlyConfirmedCallInOriginalDocumentReportsJoined() throws {
        let before = try XCTUnwrap(page([mic, camera, join]))
        let active = [mic, camera, Page.Button(node: 30, kind: .leave)]
        XCTAssertEqual(before.joinFeedback(page(active)), "Joined Google Meet.")
        XCTAssertTrue(before.joinFeedback(before).contains("Still in preview"))
        for other in [nil, page(active, document: 11), page(active, url: room + "&other=1"),
            page([mic, camera, .init(node: 3, kind: .transfer)])] {
            XCTAssertTrue(before.joinFeedback(other).contains("unconfirmed"))
        }
    }

    func testDesktopJoinRequiresSameSourceAndDiscardsStaleTimers() throws {
        let room = try XCTUnwrap(page([mic, camera, join]))
        var hold = TimedPressBySource<ChatInput, Page>()
        let key = ChatInput.desktop(.key(3)), mouse = ChatInput.desktop(.mouse(3))
        let canceled = hold.begin(key, now: 0, duration: 1, context: room)
        XCTAssertNil(hold.release(.pad(.cross), now: 0.1))
        hold.cancel()
        XCTAssertNil(hold.release(key, now: 1))
        let current = hold.begin(mouse, now: 2, duration: 1, context: room)
        XCTAssertNil(hold.timeout(canceled))
        XCTAssertNil(hold.release(key, now: 3))
        XCTAssertNil(hold.release(.pad(.cross), now: 3))
        let result = try XCTUnwrap(hold.release(mouse, now: 3))
        XCTAssertEqual(result.gesture, .hold)
        XCTAssertEqual(result.context.plan(.meetJoin), .press(join))
        XCTAssertNil(hold.timeout(current))
        let early = hold.begin(key, now: 4, duration: 1, context: room)
        XCTAssertEqual(hold.release(key, now: 4.9)?.gesture, .tap)
        XCTAssertNil(hold.timeout(early))
    }

    func testCrossHoldOnlyResolvesOnceEvenWithLateTimer() throws {
        let room = try XCTUnwrap(page([mic, camera, join]))
        var hold = TimedPress<Page>()
        let short = hold.begin(.cross, now: 0, duration: 1, context: room)
        XCTAssertEqual(hold.release(.cross, now: 0.99)?.gesture, .tap)
        XCTAssertNil(hold.timeout(short))
        let full = hold.begin(.cross, now: 2, duration: 1, context: room)
        XCTAssertEqual(hold.release(.cross, now: 3)?.gesture, .hold)
        XCTAssertNil(hold.timeout(full))
        let long = hold.begin(.cross, now: 4, duration: 1, context: room)
        XCTAssertEqual(hold.timeout(long)?.context.plan(.meetJoin), .press(join))
        XCTAssertNil(hold.release(.cross, now: 6.1))
    }
}
