import AVFoundation
import CoreMotion
import SwiftUI
import UIKit

/// Full-screen camera to photograph a cover or a label: a square or round guide is drawn on the
/// live image to show what will be kept, the photo is cropped to it (snapped to the record's
/// edges by `FrameCropper` when it is a bit off), then shown for a retake or confirmation.
/// `onCapture` receives a 600 px square JPEG.
struct GuidedCamera: View {
    let frame: PhotoFrame
    var onCapture: (Data) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var camera = CameraSession()
    @State private var viewSize: CGSize = .zero
    @State private var review: FrameCropper.Output?
    @State private var capturing = false
    @State private var denied = false
    @State private var shots = 0
    @State private var level = CameraLevel()

    static var isAvailable: Bool {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
    }

    /// The guide, centered a bit above the middle so the shutter has room below.
    static func guideRect(in size: CGSize) -> CGRect {
        let side = min(size.width * 0.84, size.height * 0.55)
        return CGRect(x: (size.width - side) / 2, y: size.height * 0.44 - side / 2, width: side, height: side)
    }

    private var hint: LocalizedStringKey {
        if let review {
            return review.snapped ? "Adjusted to the edges automatically" : "Cropped to the frame"
        }
        return frame == .cover ? "Fit the cover inside the square" : "Fit the label inside the circle"
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if denied {
                deniedView
            } else {
                GeometryReader { proxy in
                    let guide = Self.guideRect(in: proxy.size)
                    ZStack {
                        if let review, let image = UIImage(data: review.jpeg) {
                            Image(uiImage: image)
                                .resizable()
                                .frame(width: guide.width, height: guide.height)
                                .clipShape(frame == .cover ? AnyShape(RoundedRectangle(cornerRadius: 6)) : AnyShape(.circle))
                                .position(x: guide.midX, y: guide.midY)
                                .transition(.opacity)
                        } else {
                            CameraPreview(session: camera.session)
                            GuideOverlay(frame: frame, guide: guide, isLevel: level.isLevel)
                        }
                        Text(hint)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .shadow(radius: 4)
                            .padding(.horizontal, 32)
                            .position(x: guide.midX, y: guide.minY - 36)
                    }
                    .onAppear { viewSize = proxy.size }
                    .onChange(of: proxy.size) { _, size in viewSize = size }
                }
                .ignoresSafeArea()
                controls
            }
        }
        .sensoryFeedback(.impact, trigger: shots)
        .sensoryFeedback(trigger: level.isLevel) { _, isLevel in isLevel && review == nil ? .selection : nil }
        .task {
            if await CameraSession.authorize() {
                camera.start()
                level.start()
            } else {
                denied = true
            }
        }
        .onDisappear {
            camera.stop()
            level.stop()
        }
        .statusBarHidden()
    }

    private var controls: some View {
        VStack {
            HStack {
                Button("Cancel", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .frame(width: 30, height: 30)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                Spacer()
            }
            .padding(.horizontal)
            Spacer()
            if let review {
                HStack(spacing: 16) {
                    Button("Retake", systemImage: "arrow.counterclockwise") {
                        withAnimation { self.review = nil }
                    }
                    .buttonStyle(.glass)
                    Button("Use Photo", systemImage: "checkmark") {
                        onCapture(review.jpeg)
                        dismiss()
                    }
                    .buttonStyle(.glassProminent)
                }
                .controlSize(.large)
                .frame(height: 84)
            } else {
                Button(action: capture) {
                    Circle()
                        .fill(.white)
                        .frame(width: 68, height: 68)
                        .padding(5)
                        .overlay(Circle().stroke(.white, lineWidth: 4))
                        .opacity(capturing ? 0.5 : 1)
                }
                .disabled(capturing)
                .accessibilityLabel("Take Photo")
            }
        }
        .padding(.bottom, 16)
    }

    private var deniedView: some View {
        ContentUnavailableView {
            Label("Camera Access Denied", systemImage: "camera")
        } description: {
            Text("Allow Vinyls to use the camera in Settings to photograph your records.")
        } actions: {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(.glassProminent)
            Button("Cancel") { dismiss() }
        }
        .environment(\.colorScheme, .dark)
    }

    private func capture() {
        capturing = true
        shots += 1
        let size = viewSize, guide = Self.guideRect(in: viewSize), frame = frame
        Task {
            defer { capturing = false }
            guard let data = await camera.capture() else { return }
            let output = await Task.detached(priority: .userInitiated) {
                FrameCropper.process(data, guide: guide, viewSize: size, frame: frame)
            }.value
            withAnimation { review = output }
        }
    }
}

/// Dims the live image outside the guide and outlines it, in green once the phone is level.
/// A circle shows no rotation, so the label guide adds a dashed cross and four ticks (to line up
/// the label's text) and marks the center hole.
private struct GuideOverlay: View {
    let frame: PhotoFrame
    let guide: CGRect
    let isLevel: Bool

    var body: some View {
        Canvas { context, size in
            let shape = frame == .cover
                ? Path(roundedRect: guide, cornerRadius: 6)
                : Path(ellipseIn: guide)
            var dimmed = Path(CGRect(origin: .zero, size: size))
            dimmed.addPath(shape)
            context.fill(dimmed, with: .color(.black.opacity(0.55)), style: FillStyle(eoFill: true))
            context.stroke(shape, with: .color(isLevel ? .green : .white), lineWidth: isLevel ? 3 : 2)
            if frame == .label {
                let center = CGPoint(x: guide.midX, y: guide.midY), radius = guide.width / 2
                var cross = Path()
                cross.move(to: CGPoint(x: guide.minX, y: center.y))
                cross.addLine(to: CGPoint(x: guide.maxX, y: center.y))
                cross.move(to: CGPoint(x: center.x, y: guide.minY))
                cross.addLine(to: CGPoint(x: center.x, y: guide.maxY))
                context.stroke(cross, with: .color(.white.opacity(0.4)), style: StrokeStyle(lineWidth: 1, dash: [6, 6]))
                var ticks = Path()
                for (dx, dy) in [(0.0, -1.0), (1.0, 0.0), (0.0, 1.0), (-1.0, 0.0)] {
                    ticks.move(to: CGPoint(x: center.x + dx * (radius + 4), y: center.y + dy * (radius + 4)))
                    ticks.addLine(to: CGPoint(x: center.x + dx * (radius + 18), y: center.y + dy * (radius + 18)))
                }
                context.stroke(ticks, with: .color(isLevel ? .green : .white), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                let hole = guide.width * 0.035
                let holeRect = CGRect(x: guide.midX - hole, y: guide.midY - hole, width: hole * 2, height: hole * 2)
                context.stroke(Path(ellipseIn: holeRect), with: .color(.white.opacity(0.8)), lineWidth: 1.5)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Whether the phone is held level: flat (over a record on a table) or upright (facing one on a
/// shelf), within a few degrees, from gravity. Rotation around the lens can't be read this way:
/// the label guide's cross covers that. No permission is needed for device motion.
@Observable
final class CameraLevel {
    private(set) var isLevel = false

    @ObservationIgnored private let manager = CMMotionManager()
    /// Hysteresis, so the guide doesn't flicker at the limit.
    private static let enter = 3.0, exit = 5.0

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1 / 20
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let gravity = motion?.gravity else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                // Degrees from flat (gravity along the screen's normal) and from upright portrait.
                let flat = acos(min(1, abs(gravity.z))) * 180 / .pi
                let upright = acos(min(1, abs(gravity.y))) * 180 / .pi
                let deviation = min(flat, upright)
                let level = self.isLevel ? deviation < Self.exit : deviation < Self.enter
                if level != self.isLevel { self.isLevel = level }
            }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }
}

/// Live camera image, aspect-filled (as `FrameCropper.imageRect` assumes).
private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        override func layoutSubviews() {
            super.layoutSubviews()
            if let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}
}

/// Back camera session and photo capture, configured and run on its own queue.
nonisolated final class CameraSession: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "app.vinyls.camera")
    private var configured = false
    private var continuation: CheckedContinuation<Data?, Never>?

    static func authorize() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }

    func start() {
        queue.async { [self] in
            if !configured { configure() }
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configure() {
        configured = true
        session.beginConfiguration()
        session.sessionPreset = .photo
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
           let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
            session.addInput(input)
        }
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.maxPhotoQualityPrioritization = .balanced
        }
        session.commitConfiguration()
    }

    /// A photo (HEIC/JPEG data, portrait), or `nil` on failure.
    func capture() async -> Data? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard session.isRunning, self.continuation == nil else {
                    continuation.resume(returning: nil)
                    return
                }
                self.continuation = continuation
                if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                    connection.videoRotationAngle = 90
                }
                let settings = AVCapturePhotoSettings()
                settings.photoQualityPrioritization = .balanced
                output.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async { [self] in
            continuation?.resume(returning: data)
            continuation = nil
        }
    }
}
