import AVFoundation
import SwiftUI
import VisionKit

/// Live EAN / UPC scanner backed by VisionKit's `DataScannerViewController`.
/// The camera only runs while `isActive` is true.
struct BarcodeScanner: UIViewControllerRepresentable {
    var isActive: Bool
    let onScan: (String) -> Void

    /// Makes the barcode look bigger: without it, people move closer to fill the screen, and the image
    /// blurs (iPhones don't focus closer than 15 to 24 cm).
    nonisolated static let zoom: CGFloat = 1.5

    static var isAvailable: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isPinchToZoomEnabled: true,
            // It may say to move closer, where the image blurs.
            isGuidanceEnabled: false,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        context.coordinator.zoomWhenRunning(scanner)
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onScan = onScan
        if isActive, !scanner.isScanning {
            try? scanner.startScanning()
        } else if !isActive, scanner.isScanning {
            scanner.stopScanning()
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        coordinator.stopObserving()
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onScan: (String) -> Void
        private weak var scanner: DataScannerViewController?
        private var runningObserver: (any NSObjectProtocol)?

        init(onScan: @escaping (String) -> Void) {
            self.onScan = onScan
        }

        /// Zooms in each time the camera has started; pinching still changes it. Set on the camera
        /// itself: the scanner's own `zoomFactor`, even just read, can freeze the app for several
        /// seconds around a start.
        func zoomWhenRunning(_ scanner: DataScannerViewController) {
            self.scanner = scanner
            runningObserver = NotificationCenter.default.addObserver(
                forName: AVCaptureSession.didStartRunningNotification, object: nil, queue: .main
            ) { [weak self] notification in
                let inputs = (notification.object as? AVCaptureSession)?.inputs ?? []
                nonisolated(unsafe) let camera = inputs.lazy
                    .compactMap { ($0 as? AVCaptureDeviceInput)?.device }
                    .first { $0.hasMediaType(.video) }
                MainActor.assumeIsolated {
                    // Not when another camera of the app starts.
                    guard let camera, let scanner = self?.scanner, scanner.isScanning else { return }
                    DispatchQueue.global(qos: .userInitiated).async { Self.zoomIn(camera) }
                }
            }
        }

        nonisolated private static func zoomIn(_ camera: AVCaptureDevice) {
            // The scanner may use several cameras as one: along with the ultra-wide camera, whose image
            // is 1, the main one starts at 2.
            let startsUltraWide = camera.constituentDevices.first?.deviceType == .builtInUltraWideCamera
            let mainCamera = startsUltraWide ? camera.virtualDeviceSwitchOverVideoZoomFactors.first.map(CGFloat.init(truncating:)) ?? 1 : 1
            guard (try? camera.lockForConfiguration()) != nil else { return }
            camera.videoZoomFactor = min(mainCamera * BarcodeScanner.zoom, camera.maxAvailableVideoZoomFactor)
            camera.unlockForConfiguration()
        }

        func stopObserving() {
            if let runningObserver { NotificationCenter.default.removeObserver(runningObserver) }
            runningObserver = nil
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let barcode) = item, let payload = barcode.payloadStringValue {
                    onScan(payload)
                    return
                }
            }
        }

        func dataScanner(_ scanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            if case .barcode(let barcode) = item, let payload = barcode.payloadStringValue {
                onScan(payload)
            }
        }
    }
}
