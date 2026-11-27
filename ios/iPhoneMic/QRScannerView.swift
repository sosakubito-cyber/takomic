import SwiftUI
import VisionKit

/// Full-screen QR scanner (VisionKit). Calls `onCode` once with the first takomic:// URL.
struct QRScannerView: UIViewControllerRepresentable {
    var onCode: (URL) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        try? vc.startScanning()
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    static var isAvailable: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (URL) -> Void
        private var done = false
        init(onCode: @escaping (URL) -> Void) { self.onCode = onCode }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard !done else { return }
            for item in items {
                if case .barcode(let b) = item, let s = b.payloadStringValue,
                   let url = URL(string: s), url.scheme == "takomic" {
                    done = true
                    scanner.stopScanning()
                    onCode(url)
                    return
                }
            }
        }
    }
}
