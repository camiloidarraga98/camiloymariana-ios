import AVFoundation
import MercadoCore
import SwiftUI
import UIKit
import Vision
import VisionKit

/// Mounted only after the user opens the barcode reader. No captured image
/// leaves VisionKit. Manual entry also works with camera permission denied.
@MainActor struct BarcodeCapture: View {
    let didRead: (RetailBarcode) -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var manual = false
    @State private var cameraReady = false
    @State private var message: String?
    @State private var showSettings = false
    @State private var number = ""
    @State private var compressedUPC = false
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 16) {
            if manual {
                manualForm
            } else if cameraReady && phase == .active {
                CodeCamera { code in
                    if let code { didRead(code) }
                    else { fallback("No se pudo leer el código. Verifica los dígitos del empaque.") }
                } unavailable: {
                    fallback("La cámara dejó de estar disponible.")
                }
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .frame(maxHeight: .infinity)
                .accessibilityLabel("Cámara para códigos de barras")
                Text("Centra un solo código en la cámara.").font(.subheadline)
                Button("Escribir código") { manual = true }
                    .frame(minHeight: 44)
            } else {
                Spacer()
                ProgressView("Preparando la cámara…")
                Button("Escribir código") { manual = true }.frame(minHeight: 44)
                Spacer()
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .task(id: manual) {
            if !manual { await prepareCamera() }
        }
    }

    private var manualForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "barcode").font(.system(size: 46)).foregroundStyle(Palette.olive)
                Text("Código de barras").font(.system(.title2, design: .serif))
                if let message { Text(message).font(.subheadline).foregroundStyle(Palette.muted) }
                if showSettings, let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("Abrir ajustes de cámara") { openURL(url) }
                }
                TextField("Número del empaque", text: $number)
                    .keyboardType(.numberPad).focused($typing)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("barcode-number")
                if number.filter(\.isNumber).count == 8 {
                    Toggle("Formato UPC-E", isOn: $compressedUPC).tint(Palette.olive)
                }
                Text("Usa los 8, 12, 13 o 14 dígitos, incluidos los ceros iniciales.")
                    .font(.footnote).foregroundStyle(Palette.muted)
                Button {
                    let compressed = number.filter(\.isNumber).count == 8 && compressedUPC
                    if let code = RetailBarcode(number, compressedUPC: compressed) {
                        typing = false
                        didRead(code)
                    } else {
                        message = "El número no es válido. Revisa todos los dígitos y el formato."
                    }
                } label: {
                    Text("Buscar código").frame(maxWidth: .infinity, minHeight: 40)
                }
                .accessibilityIdentifier("barcode-search")
                .buttonStyle(MarketActionStyle()).disabled(number.isEmpty)
                if DataScannerViewController.isSupported {
                    Button("Volver a la cámara") { typing = false; manual = false }
                        .frame(minHeight: 44)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.scrollDismissesKeyboard(.interactively)
    }

    private func fallback(_ reason: String) {
        cameraReady = false
        message = reason
        manual = true
    }

    private func prepareCamera() async {
        cameraReady = false
        showSettings = false
        message = nil
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--uitesting") {
            manual = true
            return
        }
        #endif
        guard DataScannerViewController.isSupported else {
            return fallback("Este dispositivo permite introducir el número manualmente.")
        }
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .video)
        }
        guard !Task.isCancelled else { return }
        let permission = AVCaptureDevice.authorizationStatus(for: .video)
        guard permission == .authorized else {
            showSettings = permission == .denied
            return fallback("La cámara no tiene permiso. Puedes escribir el código aquí.")
        }
        guard DataScannerViewController.isAvailable else {
            return fallback("La cámara no está disponible en este momento.")
        }
        cameraReady = true
    }
}

@MainActor private struct CodeCamera: UIViewControllerRepresentable {
    let result: (RetailBarcode?) -> Void
    let unavailable: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let camera = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean8, .ean13, .upce, .itf14])],
            qualityLevel: .balanced, recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false, isPinchToZoomEnabled: true,
            isGuidanceEnabled: true, isHighlightingEnabled: true
        )
        camera.delegate = context.coordinator
        Task { @MainActor [weak camera] in
            guard let camera, camera.delegate != nil else { return }
            do { try camera.startScanning() }
            catch { unavailable() }
        }
        return camera
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ camera: DataScannerViewController, coordinator: Coordinator) {
        camera.delegate = nil
        camera.stopScanning()
    }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let view: CodeCamera
        private var finished = false
        init(_ view: CodeCamera) { self.view = view }

        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard !finished else { return }
            for case .barcode(let barcode) in addedItems {
                guard let raw = barcode.payloadStringValue else { continue }
                finished = true
                scanner.stopScanning()
                let upce = barcode.observation.symbology == .upce && raw.count == 8
                view.result(RetailBarcode(raw, compressedUPC: upce))
                return
            }
        }

        func dataScanner(_ scanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            guard !finished else { return }
            finished = true
            view.unavailable()
        }
    }
}
