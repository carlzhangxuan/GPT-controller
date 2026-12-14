import AVFoundation
import CoreAudio
import XCTest

@testable import SenseControl

final class CameraDeviceControlsTests: XCTestCase {
    func testDiscoveryExcludesCaptureCardAndVirtualDevices() {
        let usb = Int32(kAudioDeviceTransportTypeUSB)
        XCTAssertTrue(CameraChoice.isCamera(model: "UVC Camera VendorID_1133 ProductID_2195", transport: usb))
        XCTAssertTrue(CameraChoice.isCamera(model: "Other camera", transport: usb))
        XCTAssertFalse(CameraChoice.isCamera(model: "UVC Camera VendorID_4057 ProductID_156", transport: usb))
        XCTAssertFalse(CameraChoice.isCamera(model: "Virtual", transport: Int32(kAudioDeviceTransportTypeVirtual)))
    }

    func testSavedQualityFallsBackToAutoOnAnotherCamera() {
        let camera = CameraChoice(id: "other", name: "Built-in", qualities: [.automatic, .hd])
        XCTAssertEqual(camera.supportedQuality(.hd), .hd)
        XCTAssertEqual(camera.supportedQuality(.fullHD), .automatic)
    }

    func testNoCameraAndDeniedAccessNeverConfigureACaptureSession() {
        var requests = 0
        let preview = CameraPreview(
            request: { requests += 1; $0(false) },
            prepare: { _, _, _ in XCTFail("Unexpected camera configuration") })
        XCTAssertEqual(preview.state, .idle)
        preview.start(id: "", quality: .automatic)
        XCTAssertEqual(requests, 0)
        preview.start(id: "one", quality: .hd)
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(preview.state, .denied)
        XCTAssertFalse(preview.active)
        XCTAssertNil(preview.layer)
    }

    func testSwitchingCameraWhileWaitingForAccessDiscardsOldPermission() {
        var permission: ((Bool) -> Void)?
        var opened: [String] = []
        let preview = CameraPreview(
            request: { permission = $0 },
            prepare: { id, quality, ready in
                opened.append(id)
                XCTAssertEqual(quality, .fullHD)
                ready(nil)
            })
        preview.start(id: "one", quality: .hd)
        XCTAssertEqual(preview.state, .opening)
        let firstPermission = permission
        preview.stop()
        preview.start(id: "two", quality: .fullHD)
        firstPermission?(true)
        XCTAssertTrue(opened.isEmpty)
        XCTAssertEqual(preview.cameraID, "two")
        permission?(true)
        XCTAssertEqual(opened, ["two"])
        XCTAssertEqual(preview.state, .failed)
        XCTAssertNil(preview.cameraID)
    }

    func testClosingPreviewInvalidatesPendingConfigurationAndIgnoresDoubleClick() {
        var prepared: ((AVCaptureSession?) -> Void)?
        var attempts = 0
        let preview = CameraPreview(
            request: { $0(true) },
            prepare: { _, _, ready in attempts += 1; prepared = ready })
        preview.start(id: "one", quality: .automatic)
        preview.start(id: "one", quality: .automatic)
        XCTAssertEqual(attempts, 1)
        preview.stop()
        preview.stop()
        prepared?(nil)
        XCTAssertEqual(preview.state, .idle)
        XCTAssertFalse(preview.active)
        XCTAssertNil(preview.layer)
    }
}
