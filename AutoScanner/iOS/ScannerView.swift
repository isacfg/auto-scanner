import AVFoundation
import SwiftUI

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView { let view = PreviewView(); view.previewLayer.session = session; return view }
    func updateUIView(_ uiView: PreviewView, context: Context) { uiView.previewLayer.session = session }
}

final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    override func layoutSubviews() { super.layoutSubviews(); previewLayer.videoGravity = .resizeAspectFill }
}

struct ScannerView: View {
    @StateObject private var controller: CameraCaptureController
    @State private var showDetails = false

    init(controller: CameraCaptureController) { _controller = StateObject(wrappedValue: controller) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(session: controller.session).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Label("\(controller.capturedCount)", systemImage: "photo.stack")
                        .font(.headline.monospacedDigit()).foregroundStyle(.white)
                    Spacer()
                    Button(controller.state == .paused ? "Retomar" : "Pausar") { controller.state == .paused ? controller.resume() : controller.pause() }
                        .buttonStyle(.bordered).tint(.white)
                }.padding()
                Spacer()
                RoundedRectangle(cornerRadius: 20).stroke(controller.gateEvaluation.automaticReady ? .green : .white.opacity(0.7), style: StrokeStyle(lineWidth: 3, dash: controller.state == .awaitingRemoval(side: .front) ? [10] : []))
                    .frame(width: 300, height: 220)
                Spacer()
                VStack(alignment: .leading, spacing: 12) {
                    Text(message).font(.headline)
                    if let warning = controller.gateEvaluation.warnings.first { Text("Aviso: \(warning)").font(.subheadline).foregroundStyle(.orange) }
                    HStack {
                        Picker("Modo", selection: $controller.mode) { ForEach(CaptureMode.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                        Toggle("Verso", isOn: $controller.backCaptureEnabled).labelsHidden().accessibilityLabel("Capturar verso")
                            .disabled(controller.state != .awaitingFrontPlacement)
                    }
                    if controller.state == .awaitingRemoval(side: .front) {
                        Button("Foto removida — continuar para o verso") { controller.confirmFrontRemoval() }
                            .buttonStyle(.borderedProminent)
                    }
                    if controller.state == .awaitingRemoval(side: .back) {
                        Button("Verso removido — próxima fotografia") { controller.confirmBackRemoval() }
                            .buttonStyle(.borderedProminent)
                    }
                    #if targetEnvironment(simulator)
                    Button("Simular captura") { controller.simulateCapture() }
                        .buttonStyle(.borderedProminent)
                        .accessibilityHint("Disponível apenas no simulador para validar a interface sem câmera física")
                    #endif
                }.padding().frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white).background(.ultraThinMaterial)
            }
        }
        .task { controller.start() }
        .onDisappear { controller.stop() }
        .sheet(isPresented: $showDetails) { Text("Os valores de gate estão em capture-gates-v1-unvalidated e ainda não foram calibrados em aparelho real.").padding() }
        .accessibilityElement(children: .contain)
    }

    private var message: String {
        if controller.permissionDenied { return "Permita o acesso à câmera para começar." }
        if controller.state == .awaitingRemoval(side: .front) { return "Remova a fotografia e confirme para capturar o verso." }
        if controller.state == .awaitingRemoval(side: .back) { return "Remova a fotografia para continuar." }
        if controller.state == .awaitingBackPlacement { return "Enquadre o verso da fotografia." }
        if controller.state == .completed { return "Captura concluída." }
        if let reason = controller.gateEvaluation.blockingReason { return reason }
        if controller.gateEvaluation.automaticReady { return "Capturando automaticamente…" }
        return "Enquadre uma fotografia impressa"
    }
}
