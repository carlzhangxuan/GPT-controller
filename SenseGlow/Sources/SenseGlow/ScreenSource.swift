import AppKit
import ScreenCaptureKit
import GlowCore

/// Each instance handles a single picker session. Screen frames never leave
/// the sample queue. Downsampling happens in ScreenCaptureKit before mapping.
final class ScreenSource: NSObject, SCContentSharingPickerObserver, SCStreamOutput, SCStreamDelegate {
    private let delivery = DispatchQueue(label: "SenseGlow.Edges", qos: .userInitiated)
    private var sampler = EdgeSampler()
    private let colors: (StripFrame) -> Void
    private let selected: (String) -> Void
    private let failure: (String) -> Void
    private var stream: SCStream?
    private var active = false
    private var picker: SCContentSharingPicker { .shared }

    init(colors: @escaping (StripFrame) -> Void, selected: @escaping (String) -> Void,
         failure: @escaping (String) -> Void) {
        self.colors = colors
        self.selected = selected
        self.failure = failure
    }

    func choose() {
        var options = SCContentSharingPickerConfiguration()
        options.allowedPickerModes = .singleDisplay
        options.allowsChangingSelectedContent = false
        picker.defaultConfiguration = options
        picker.maximumStreamCount = 1
        picker.add(self)
        active = true
        picker.isActive = true
        picker.present(using: .display)
    }

    func stop() {
        guard active else { return }
        active = false
        picker.remove(self)
        picker.isActive = false
        if let stream {
            try? stream.removeStreamOutput(self, type: .screen)
            stream.stopCapture { _ in }
        }
        stream = nil
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        onMain { $0.failure("Display selection cancelled.") }
    }

    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        onMain { $0.failure("macOS could not open the display picker. Try again.") }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter,
                              for stream: SCStream?) {
        onMain { owner in
            guard owner.stream == nil else { return }
            guard filter.style == .display else {
                owner.failure("Select a full display for Screen Sync.")
                return
            }
            var name = "Selected display"
            if #available(macOS 15.2, *), let id = filter.includedDisplays.first?.displayID {
                name = NSScreen.screens.first {
                    ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
                }?.localizedName ?? name
            }
            owner.selected(name)
            owner.start(filter)
        }
    }

    private func start(_ filter: SCContentFilter) {
        let config = SCStreamConfiguration()
        // Preserve every edge, even for a rotated display. Samples are
        // normalized by width and height independently, not by pixel aspect.
        config.width = StripFrame.top * 12
        config.height = StripFrame.sides * 12
        config.preservesAspectRatio = false
        config.scalesToFit = true
        config.queueDepth = 3
        config.minimumFrameInterval = CMTime(value: 1, timescale: 24)
        config.showsCursor = false
        config.capturesAudio = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.streamName = "Sense Glow · Screen Sync"
        let source = SCStream(filter: filter, configuration: config, delegate: self)
        stream = source
        do {
            try source.addStreamOutput(self, type: .screen, sampleHandlerQueue: delivery)
            source.startCapture { [weak self, source] error in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.active, self.stream === source else {
                        if error == nil { source.stopCapture { _ in } }
                        return
                    }
                    if error != nil { self.failure("Screen Sync could not start. Choose the display again.") }
                }
            }
        } catch {
            failure("Unable to attach the display. Please try again.")
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onMain { $0.failure("Display sharing ended. Choose a display to restart.") }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: raw) else { return }
        process(image: buffer.imageBuffer, status: status)
    }

    func process(image: CVPixelBuffer?, status: SCFrameStatus) {
        switch status {
        case .idle: return // Static desktops can produce idle notifications indefinitely.
        case .started, .complete: break
        case .blank, .suspended, .stopped:
            sampler.reset()
            colors(.off)
            return
        @unknown default: return
        }
        guard let image, CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let address = CVPixelBufferGetBaseAddress(image) else { return }
        let size = CVPixelBufferGetBytesPerRow(image) * CVPixelBufferGetHeight(image)
        let data = UnsafeRawBufferPointer(start: address, count: size)
        if let frame = sampler.sample(bgra: data, width: CVPixelBufferGetWidth(image),
                                      height: CVPixelBufferGetHeight(image),
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(image)) {
            colors(frame)
        }
    }

    private func onMain(_ operation: @escaping (ScreenSource) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.active else { return }
            operation(self)
        }
    }
}
