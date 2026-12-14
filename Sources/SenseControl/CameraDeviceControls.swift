import AVFoundation
import CoreAudio
import SwiftUI

struct CameraChoice: Identifiable, Equatable {
    let id: String
    let name: String
    var qualities: [Quality] = [.automatic]

    enum Quality: String, CaseIterable {
        case automatic = "Auto", hd = "720p", fullHD = "1080p"

        var preset: AVCaptureSession.Preset? {
            switch self {
            case .automatic: return nil
            case .hd: return .hd1280x720
            case .fullHD: return .hd1920x1080
            }
        }
    }

    // Discovery reads device metadata only. A USB capture card also advertises itself as a camera.
    static func available() -> [Self] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external, .builtInWideAngleCamera], mediaType: .video, position: .unspecified)
        return discovery.devices.compactMap { device in
            guard device.isConnected, !device.isSuspended, !device.isContinuityCamera,
                isCamera(model: device.modelID, transport: device.transportType)
            else { return nil }
            let qualities = Quality.allCases.filter { $0.preset.map(device.supportsSessionPreset) ?? true }
            return Self(id: device.uniqueID, name: device.localizedName, qualities: qualities)
        }
    }

    static func isCamera(model: String, transport: Int32) -> Bool {
        let elgato4KX = "UVC Camera VendorID_4057 ProductID_156"
        return transport != kAudioDeviceTransportTypeVirtual && model != elgato4KX
    }

    func supportedQuality(_ preference: Quality) -> Quality {
        qualities.contains(preference) ? preference : .automatic
    }
}

// Configuration and start/stop are serialized off the UI thread. No data outputs, audio inputs,
// files or network connections are used. Only the preview layer receives video.
final class CameraPreview: ObservableObject {
    enum State { case idle, opening, live, denied, failed }
    typealias Prepare = (String, CameraChoice.Quality, @escaping (AVCaptureSession?) -> Void) -> Void

    @Published private(set) var state = State.idle
    private(set) var layer: AVCaptureVideoPreviewLayer?
    private(set) var cameraID: String?
    private let request: (@escaping (Bool) -> Void) -> Void
    private let prepare: Prepare
    private static let queue = DispatchQueue(label: "SenseControl.camera.preview")
    private var generation = 0
    private var session: AVCaptureSession?
    var active: Bool { state == .opening || state == .live }

    init(
        request: @escaping (@escaping (Bool) -> Void) -> Void = CameraPreview.requestAccess,
        prepare: @escaping Prepare = CameraPreview.configure
    ) {
        self.request = request
        self.prepare = prepare
    }

    static func requestAccess(_ completion: @escaping (Bool) -> Void) {
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil
        else { return completion(false) }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { allowed in
                DispatchQueue.main.async { completion(allowed) }
            }
        default: completion(false)
        }
    }

    static func configure(
        id: String, quality: CameraChoice.Quality, completion: @escaping (AVCaptureSession?) -> Void
    ) {
        queue.async {
            let ready = makeSession(id: id, quality: quality)
            DispatchQueue.main.async { completion(ready) }
        }
    }

    private static func makeSession(id: String, quality: CameraChoice.Quality) -> AVCaptureSession? {
        guard let device = AVCaptureDevice(uniqueID: id), device.hasMediaType(.video),
            device.isConnected, !device.isSuspended,
            let input = try? AVCaptureDeviceInput(device: device)
        else { return nil }
        let session = AVCaptureSession()
        guard session.canAddInput(input) else { return nil }
        session.addInput(input)
        if let preset = quality.preset {
            guard session.canSetSessionPreset(preset) else { return nil }
            session.sessionPreset = preset
        }
        return session
    }

    func start(id: String, quality: CameraChoice.Quality) {
        guard !active, !id.isEmpty else { return }
        generation &+= 1
        let token = generation
        cameraID = id
        state = .opening
        request { [weak self] allowed in
            guard let self, self.generation == token else { return }
            guard allowed else { return self.stop(.denied) }
            self.prepare(id, quality) { [weak self] session in
                guard let self, self.generation == token else { return }
                guard let session else { return self.stop(.failed) }
                let layer = AVCaptureVideoPreviewLayer(session: session)
                layer.videoGravity = .resizeAspect
                if let connection = layer.connection, connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = false
                }
                self.layer = layer
                self.session = session
                Self.queue.async { [weak self] in
                    session.startRunning()
                    let running = session.isRunning
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.generation == token else { return }
                        if running { self.state = .live } else { self.stop(.failed) }
                    }
                }
            }
        }
    }

    func interrupted(_ notification: Notification) {
        guard let session, notification.object as? AVCaptureSession === session else { return }
        stop(.failed)
    }

    func stop(_ next: State = .idle) {
        generation &+= 1
        if let session { Self.queue.async { session.stopRunning() } }
        session = nil
        layer = nil
        cameraID = nil
        state = next
    }

    deinit {
        if let session { Self.queue.async { session.stopRunning() } }
    }
}

private struct CameraSurface: NSViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        if view.layer !== layer { view.layer = layer }
    }
}

struct CameraDeviceControls: View {
    let cameras: [CameraChoice]
    @Binding var selection: String
    @AppStorage("camera.preview.mirror") private var mirror = false
    @AppStorage("camera.preview.quality") private var quality = CameraChoice.Quality.automatic
    @StateObject private var preview = CameraPreview()

    private var camera: CameraChoice? { cameras.first { $0.id == selection } ?? cameras.first }
    private var resolution: CameraChoice.Quality {
        camera?.supportedQuality(quality) ?? .automatic
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Picker("Camera", selection: Binding(get: { camera?.id ?? "" }, set: { selection = $0 })) {
                    if cameras.isEmpty { Text("No camera").tag("") }
                    ForEach(cameras) { camera in Text(camera.name).tag(camera.id) }
                }
                .disabled(cameras.isEmpty)
                Button {
                    if preview.active { preview.stop() }
                    else if let camera { preview.start(id: camera.id, quality: resolution) }
                } label: {
                    Label(preview.active ? "Stop preview" : "Start preview",
                        systemImage: preview.active ? "stop.fill" : "video.fill")
                        .frame(minWidth: 108)
                }.disabled(camera == nil)
            }
            ZStack {
                if preview.state == .live, let layer = preview.layer {
                    Color.black
                    CameraSurface(layer: layer).scaleEffect(x: mirror ? -1 : 1, y: 1)
                } else {
                    Color.secondary.opacity(0.07)
                    placeholder
                }
            }
            .frame(minHeight: 150, idealHeight: 250, maxHeight: 320)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            HStack {
                Picker("Quality", selection: Binding(get: { resolution }, set: { quality = $0 })) {
                    ForEach(camera?.qualities ?? [.automatic], id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).frame(maxWidth: 260)
                .disabled(preview.active || (camera?.qualities.count ?? 0) < 2)
                Spacer()
                Toggle("Mirror preview", isOn: $mirror).disabled(camera == nil)
            }
            Text("Local preview only. ChatGPT’s camera settings stay unchanged.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .onChange(of: camera?.id) { _, _ in preview.stop() }
        .onDisappear { preview.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in preview.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSWindow.willMiniaturizeNotification))) { note in
            if (note.object as? NSWindow)?.identifier == ChromeMeet.panelIdentifier { preview.stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)
            .receive(on: DispatchQueue.main)) { note in
            if let device = note.object as? AVCaptureDevice, device.uniqueID == preview.cameraID { preview.stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.runtimeErrorNotification)
            .merge(with: NotificationCenter.default.publisher(for: AVCaptureSession.wasInterruptedNotification),
                NotificationCenter.default.publisher(for: AVCaptureSession.didStopRunningNotification))
            .receive(on: DispatchQueue.main)) {
            preview.interrupted($0)
        }
    }

    @ViewBuilder private var placeholder: some View {
        switch preview.state {
        case .idle, .live:
            VStack(spacing: 9) {
                Image(systemName: "video.slash").font(.system(size: 28))
                Text(camera == nil ? "No camera connected" : "Preview off")
            }.foregroundStyle(.secondary)
        case .opening: ProgressView("Opening camera…").controlSize(.small)
        case .failed: Label("Camera unavailable. Check the connection and try again.", systemImage: "video.slash")
        case .denied:
            VStack(spacing: 8) {
                Text("Camera access is off.")
                Button("Open Camera settings") { Service.settings("com.apple.preference.security?Privacy_Camera") }
            }
        }
    }
}
