import Combine
import GameController
import Metal
import XCTest

@testable import ControllerCore
@testable import SenseControl

@MainActor
final class ControllerDisplayTests: XCTestCase {
    func testCatalogIntegrityAndOfficialPhotoDestinations() {
        let colors = PadColor.catalog
        XCTAssertEqual(colors.count, 48)
        XCTAssertEqual(Set(colors.map(\.id)).count, colors.count)
        XCTAssertEqual(colors.filter(\.edge).count, 3)
        XCTAssertEqual(colors.compactMap(\.code).count, 39)
        for color in colors {
            XCTAssertEqual(color.rgb.count, 6)
            XCTAssertNotNil(UInt32(color.rgb, radix: 16))
            for url in [color.image, color.page] {
                XCTAssertEqual(url.scheme, "https")
                XCTAssertTrue(url.host?.hasSuffix(".playstation.com") == true)
            }
            let match = PadColor.match(model: color.edge ? .edge : .standard, code: color.code)
            XCTAssertEqual(match, color.code == nil ? nil : color)
        }
    }

    func testFactoryCodesAreScopedByControllerFamily() {
        XCTAssertEqual(PadColor.match(model: .standard, code: "03")?.name, "Nova Pink")
        XCTAssertNil(PadColor.match(model: .edge, code: "03"))
        XCTAssertEqual(PadColor.match(model: .edge, code: "01")?.name, "Midnight Black")
        XCTAssertEqual(PadColor.match(model: .edge, code: "30")?.edge, true)
        XCTAssertEqual(PadColor.match(model: .standard, code: "30")?.edge, false)
        XCTAssertNil(PadColor.match(model: .standard, code: "??"))
        XCTAssertNil(PadColor.match(model: .standard, code: nil))
    }

    func testReconnectUsesAutomaticFinishAndDropsLateRead() async throws {
        var report = [UInt8](repeating: 0, count: 64)
        report[0] = 0x20
        report[24..<28] = [9, 3, 0, 0]
        report[28..<32] = [0x77, 0, 1, 0]
        let pink = try XCTUnwrap(
            DualSenseInfo(productID: 0x0CE6, transport: "USB", report: report) { _, _ in "03" })
        let black = try XCTUnwrap(
            DualSenseInfo(productID: 0x0DF2, transport: "USB", report: report) { _, _ in "01" })
        var results = [pink, black]
        let display = ControllerDisplay { results.removeFirst() }
        let ready = expectation(description: "Second controller detected")
        let observer = display.$info.compactMap { $0 }.sink { details in
            XCTAssertEqual(details, black)
            ready.fulfill()
        }
        defer { observer.cancel() }
        display.connect("DualSense")
        display.trigger(.l2, 1)
        display.stick(true, Stick(x: 1, y: 0))
        display.manual = PadColor.match(model: .standard, code: "05")
        XCTAssertEqual(display.finish?.name, "Starlight Blue")
        display.connect(nil)
        XCTAssertNil(display.manual)
        XCTAssertNil(display.finish)
        XCTAssertEqual(display.triggers, .zero)
        XCTAssertEqual(display.sticks, .zero)
        display.connect("DualSense Edge")
        await fulfillment(of: [ready], timeout: 3)
        XCTAssertEqual(display.finish?.name, "Midnight Black")
        XCTAssertEqual(display.model, .edge)
        XCTAssertFalse(display.reading)
        display.manual = PadColor.match(model: .edge, code: "30")
        XCTAssertEqual(display.finish?.name, "30th Anniversary")
        display.manual = nil
        XCTAssertEqual(display.finish, display.detected)
    }

    func testInvalidBatteryReportsDoNotProduceFakeEmptyOrFullValues() {
        XCTAssertEqual(ControllerDisplay.percent(0.345, .discharging), 35)
        XCTAssertEqual(ControllerDisplay.percent(0, .full), 100)
        XCTAssertEqual(ControllerDisplay.percent(0.6, .unknown), 60)
        XCTAssertNil(ControllerDisplay.percent(0, .unknown))
        XCTAssertNil(ControllerDisplay.percent(-1, .charging))
        XCTAssertNil(ControllerDisplay.percent(.nan, .discharging))
    }

    func testInputIsBoundedAndUsesTheExpectedShaderChannels() {
        let display = ControllerDisplay { nil }
        display.trigger(.l2, -1)
        display.trigger(.r2, 3)
        display.trigger(.l1, 1)
        display.stick(true, Stick(x: 0.03, y: -0.02))
        display.stick(false, Stick(x: -2, y: 0))
        var pose = display.pose(keys: [.cross, .right, .l3], connected: true)
        let frame = pose.frame(aspect: 1.7)
        XCTAssertEqual(frame.count, 10)
        XCTAssertEqual(frame[3], [0, 0, -1, 0])
        XCTAssertEqual(frame[4], [0, 1, 0, 0])
        XCTAssertEqual(frame[5], [0, 0, 1, 0])
        XCTAssertEqual(frame[6], [0, 1, 0, 0])
        XCTAssertEqual(frame[8], [1, 0, 0, 0])
        XCTAssertEqual(frame[9], .zero)
        pose.lightBar = .zero
        XCTAssertEqual(pose.frame(aspect: 1.7)[9], [0, 0, 0, 1])
        pose.lightBar = [0.125, 0.375, 1]
        XCTAssertEqual(pose.frame(aspect: 1.7)[9], [0.125, 0.375, 1, 1])
        pose.reduceMotion = true
        XCTAssertLessThan(pose.frame(aspect: 1.7)[0].x, frame[0].x)
        display.trigger(.r2, .nan)
        display.stick(false, Stick(x: .nan, y: .infinity))
        XCTAssertEqual(display.sticks, .zero)
        XCTAssertEqual(display.triggers, .zero)
    }

    func testBundledMeshAndFailureFallback() throws {
        let data = try Data(contentsOf: XCTUnwrap(PadResources.url("Pad.bin")))
        let mesh = try XCTUnwrap(PadMesh(data))
        XCTAssertGreaterThan(mesh.indexCount, 100_000)
        XCTAssertNil(PadMesh(Data(data.dropLast())))
        XCTAssertNil(PadMesh(Data("SC01".utf8)))
        XCTAssertNotNil(PadResources.url("Pad.metal"))
        XCTAssertNotNil(PadResources.url("Credits.txt"))
    }

    func testLightBarTracksColorOnBothModelsAndIgnoresDisconnectedInput() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal unavailable") }
        func pixels(_ pose: PadPose) async throws -> Data {
            let image = await PadRenderer.shared.image(pose, width: 320, height: 188)
            return try XCTUnwrap(image?.dataProvider?.data as Data?)
        }
        for edge in [false, true] {
            var pose = PadPose(connected: true, edge: edge)
            let standard = try await pixels(pose)
            pose.lightBar = .zero
            let dark = try await pixels(pose)
            pose.lightBar = [1, 0, 0]
            let red = try await pixels(pose)
            XCTAssertFalse(standard == dark)
            XCTAssertFalse(red == dark)
            XCTAssertFalse(red == standard)
            pose.connected = false
            let disconnected = try await pixels(pose)
            pose.lightBar = nil
            let baseline = try await pixels(pose)
            XCTAssertTrue(disconnected == baseline)
        }
    }

    func testLiveMetalRenderChangesWithButtonAndFinish() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal unavailable") }
        let pink = try XCTUnwrap(PadColor.match(model: .standard, code: "03"))
        let base = PadPose(connected: true)
        var pose = base
        pose.paint = pink.paint
        let plain = await PadRenderer.shared.image(base, width: 320, height: 188)
        let idle = await PadRenderer.shared.image(pose, width: 320, height: 188)
        pose.keys = [.cross]
        let pressed = await PadRenderer.shared.image(pose, width: 320, height: 188)
        let idleData = try XCTUnwrap(idle?.dataProvider?.data as Data?)
        XCTAssertTrue(idleData.contains { $0 > 0 })
        XCTAssertFalse(idleData == (plain?.dataProvider?.data as Data?))
        XCTAssertFalse(idleData == (pressed?.dataProvider?.data as Data?))
        XCTAssertEqual(plain?.width, 320)
        XCTAssertEqual(pressed?.width, 320)
    }
}
