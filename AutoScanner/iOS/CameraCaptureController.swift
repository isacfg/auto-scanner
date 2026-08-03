import AVFoundation
import Combine
import CoreImage
import CoreMotion
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
import Vision
import UIKit

final class CameraCaptureController: NSObject, ObservableObject {
    let session = AVCaptureSession()
    @Published private(set) var state: CaptureState = .awaitingFrontPlacement
    @Published private(set) var gateEvaluation = GateEvaluation(rigidReady: false, automaticReady: false, warnings: [], blockingReason: "Inicializando câmera…")
    @Published private(set) var capturedCount = 0
    @Published private(set) var permissionDenied = false
    @Published var mode: CaptureMode = .supported { didSet { evaluator = CaptureGateEvaluator(profile: mode == .supported ? .supported : .handheld) } }
    @Published var backCaptureEnabled = false { didSet { stateMachine.setBackPolicy(backCaptureEnabled ? .required : .disabled) } }

    private let sessionQueue = DispatchQueue(label: "auto-scanner.capture-session")
    private let analysisQueue = DispatchQueue(label: "auto-scanner.analysis")
    private let motionQueue = OperationQueue()
    private let motionManager = CMMotionManager()
    private let store: LocalLibraryStore
    private let files: AssetFileStore
    private var evaluator: CaptureGateEvaluator = .init(profile: .supported)
    private var stateMachine = CaptureStateMachine()
    private var photoOutput = AVCapturePhotoOutput()
    private var videoOutput = AVCaptureVideoDataOutput()
    private var inFlight = false
    private var inFlightSide: SideRole = .front
    private var lastObservation: VNRectangleObservation?

    init(store: LocalLibraryStore, files: AssetFileStore) {
        self.store = store
        self.files = files
        motionQueue.maxConcurrentOperationCount = 1
        super.init()
    }

    func start() {
        #if targetEnvironment(simulator)
        permissionDenied = false
        gateEvaluation = GateEvaluation(rigidReady: false, automaticReady: false, warnings: [], blockingReason: "Modo de teste do simulador — use Simular captura.")
        if ProcessInfo.processInfo.arguments.contains("-AutoScannerSimulateCapture") {
            DispatchQueue.main.async { [weak self] in self?.simulateCapture() }
        }
        return
        #else
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configureAndStart()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async { self?.permissionDenied = !granted; if granted { self?.configureAndStart() } }
            }
        default: DispatchQueue.main.async { self.permissionDenied = true; self.gateEvaluation = GateEvaluation(rigidReady: false, automaticReady: false, warnings: [], blockingReason: "Permita o acesso à câmera em Ajustes.") }
        }
        #endif
    }

    #if targetEnvironment(simulator)
    func simulateCapture() {
        switch stateMachine.state {
        case .awaitingFrontPlacement:
            stateMachine.evaluate(side: .front)
            stateMachine.beginCapture(side: .front)
            stateMachine.sidePersisted(side: .front)
            capturedCount += 1
            state = stateMachine.state
            gateEvaluation = GateEvaluation(rigidReady: true, automaticReady: false, warnings: [], blockingReason: backCaptureEnabled ? "Frente capturada. Simule a remoção para continuar." : "Frente capturada no modo de teste.")
        case .awaitingRemoval(side: .front):
            confirmFrontRemoval()
        case .awaitingBackPlacement:
            stateMachine.evaluate(side: .back)
            stateMachine.beginCapture(side: .back)
            stateMachine.sidePersisted(side: .back)
            capturedCount += 1
            state = stateMachine.state
            gateEvaluation = GateEvaluation(rigidReady: true, automaticReady: false, warnings: [], blockingReason: "Verso capturado no modo de teste.")
        case .awaitingRemoval(side: .back):
            confirmBackRemoval()
        default:
            break
        }
    }
    #endif

    func confirmFrontRemoval() {
        guard stateMachine.state == .awaitingRemoval(side: .front) else { return }
        stateMachine.removalObserved(side: .front)
        evaluator.reset()
        state = stateMachine.state
        gateEvaluation = GateEvaluation(rigidReady: false, automaticReady: false, warnings: [], blockingReason: "Enquadre o verso da fotografia.")
    }

    func confirmBackRemoval() {
        guard stateMachine.state == .awaitingRemoval(side: .back) else { return }
        stateMachine.removalObserved(side: .back)
        evaluator.reset()
        state = stateMachine.state
        gateEvaluation = GateEvaluation(rigidReady: false, automaticReady: false, warnings: [], blockingReason: "Posicione a próxima fotografia.")
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
            self.motionManager.stopDeviceMotionUpdates()
        }
    }

    func pause() { stateMachine.pause(); state = stateMachine.state }
    func resume() { stateMachine.resume(); state = stateMachine.state }

    private func configureAndStart() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo
            defer { self.session.commitConfiguration() }
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back), let input = try? AVCaptureDeviceInput(device: camera), self.session.canAddInput(input) else {
                DispatchQueue.main.async { self.gateEvaluation = GateEvaluation(rigidReady: false, automaticReady: false, warnings: [], blockingReason: "Câmera traseira indisponível.") }
                return
            }
            self.session.addInput(input)
            if self.session.canAddOutput(self.photoOutput) { self.session.addOutput(self.photoOutput); self.photoOutput.maxPhotoQualityPrioritization = .quality }
            self.videoOutput.alwaysDiscardsLateVideoFrames = true
            self.videoOutput.setSampleBufferDelegate(self, queue: self.analysisQueue)
            if self.session.canAddOutput(self.videoOutput) { self.session.addOutput(self.videoOutput) }
            if self.motionManager.isDeviceMotionAvailable {
                self.motionManager.deviceMotionUpdateInterval = 1.0 / 30.0
                self.motionManager.startDeviceMotionUpdates(to: self.motionQueue) { _, _ in }
            }
            self.session.startRunning()
            DispatchQueue.main.async { self.gateEvaluation = GateEvaluation(rigidReady: false, automaticReady: false, warnings: [], blockingReason: "Posicione uma fotografia.") }
        }
    }

    private func analyze(_ buffer: CMSampleBuffer) {
        guard !inFlight, let imageBuffer = CMSampleBufferGetImageBuffer(buffer) else { return }
        let request = VNDetectRectanglesRequest { [weak self] request, _ in
            guard let self else { return }
            let observation = (request.results as? [VNRectangleObservation])?.first
            let motion = self.motionManager.deviceMotion
            let confidence = observation.map { Double($0.confidence) } ?? 0
            let area = observation.map { Double($0.boundingBox.width * $0.boundingBox.height) } ?? 0
            let rotation = motion.map { hypot($0.rotationRate.x, hypot($0.rotationRate.y, $0.rotationRate.z)) } ?? 0
            let acceleration = motion.map { hypot($0.userAcceleration.x, hypot($0.userAcceleration.y, $0.userAcceleration.z)) } ?? 0
            let sample = CaptureGateSample(rectangleConfidence: confidence, rectangleAreaRatio: area, cornerJitter: self.cornerJitter(observation), rotationRate: rotation, userAcceleration: acceleration, sharpnessRatio: self.sharpness(of: imageBuffer))
            let evaluation = self.evaluator.append(sample)
            DispatchQueue.main.async {
                self.lastObservation = observation
                self.gateEvaluation = evaluation
                if evaluation.automaticReady {
                    let side: SideRole? = switch self.stateMachine.state {
                    case .awaitingFrontPlacement, .evaluating(side: .front): .front
                    case .awaitingBackPlacement, .evaluating(side: .back): .back
                    default: nil
                    }
                    if let side { self.capture(side: side) }
                }
            }
        }
        request.minimumConfidence = 0.85
        request.minimumAspectRatio = 0.3
        request.maximumAspectRatio = 1.0
        request.minimumSize = 0.25
        try? VNImageRequestHandler(cvPixelBuffer: imageBuffer, orientation: .right).perform([request])
    }

    private func capture(side: SideRole) {
        guard !inFlight else { return }
        switch stateMachine.state {
        case .awaitingFrontPlacement where side == .front:
            break
        case .awaitingBackPlacement where side == .back:
            break
        case .evaluating(let current) where current == side:
            break
        default:
            return
        }
        inFlight = true
        inFlightSide = side
        stateMachine.evaluate(side: side); stateMachine.beginCapture(side: side); state = stateMachine.state
        let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
        settings.photoQualityPrioritization = .balanced
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    private func cornerJitter(_ observation: VNRectangleObservation?) -> Double {
        guard let observation, let previous = lastObservation else { return 0 }
        let a = [observation.topLeft, observation.topRight, observation.bottomLeft, observation.bottomRight]
        let b = [previous.topLeft, previous.topRight, previous.bottomLeft, previous.bottomRight]
        return zip(a, b).map { hypot($0.0.x - $0.1.x, $0.0.y - $0.1.y) }.reduce(0, +) / 4
    }

    private func sharpness(of buffer: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(buffer, .readOnly); defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return 0 }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        var total = 0.0
        var count = 0
        for y in Swift.stride(from: 1, through: max(1, height - 2), by: 4) {
            let row = pixels.advanced(by: y * bytesPerRow)
            let previous = pixels.advanced(by: (y - 1) * bytesPerRow)
            let next = pixels.advanced(by: (y + 1) * bytesPerRow)
            for x in Swift.stride(from: 1, through: max(1, width - 2), by: 4) {
                let laplacian = Double(row[x]) * 4 - Double(previous[x]) - Double(next[x]) - Double(row[x - 1]) - Double(row[x + 1])
                total += abs(laplacian)
                count += 1
            }
        }
        return min(1, total / Double(max(count, 1)) / 100)
    }
}

extension CameraCaptureController: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) { analyze(sampleBuffer) }
}

extension CameraCaptureController: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        defer { inFlight = false }
        guard error == nil, let data = photo.fileDataRepresentation(), let cgImage = CIImage(data: data).flatMap({ CIContext().createCGImage($0, from: $0.extent) }) else { stateMachine.fail("Não foi possível ler a foto capturada."); state = stateMachine.state; return }
        do {
            let side = inFlightSide
            let session = try store.snapshot.sessions.first(where: { $0.backPolicy == (backCaptureEnabled ? .required : .disabled) }) ?? store.createSession(backPolicy: backCaptureEnabled ? .required : .disabled)
            let draft = try store.snapshot.inProgress ?? store.beginInProgress(sessionID: session.id)
            let sideID: UUID
            if side == .front { sideID = draft.frontSideID }
            else {
                sideID = draft.backSideID ?? UUID()
                try store.updateInProgress { $0.backSideID = sideID }
            }
            let original = AssetMetadata(kind: .original, mediaType: "public.heic", byteCount: data.count, pixelWidth: cgImage.width, pixelHeight: cgImage.height, sha256: PayloadIntegrity.sha256(data: data), sideID: sideID)
            let masterData = try makeMasterData(from: cgImage, observation: lastObservation)
            let master = AssetMetadata(kind: .master, mediaType: "public.heic", byteCount: masterData.count, pixelWidth: cgImage.width, pixelHeight: cgImage.height, sha256: PayloadIntegrity.sha256(data: masterData), parentAssetID: original.id, sideID: sideID)
            _ = try files.write(data: data, for: original); _ = try files.write(data: masterData, for: master)
            try store.registerAssets([original, master])
            try store.updateInProgress {
                if side == .front {
                    $0.frontOriginalID = original.id
                    $0.frontMasterID = master.id
                    $0.checkpoint = $0.backPolicy == .required ? .frontConfirmedAwaitingRemoval : .completing
                } else {
                    $0.backOriginalID = original.id
                    $0.backMasterID = master.id
                    $0.checkpoint = .completing
                }
            }
            if side == .front, draft.backPolicy == .required {
                stateMachine.sidePersisted(side: .front); state = stateMachine.state
                gateEvaluation = GateEvaluation(rigidReady: true, automaticReady: false, warnings: gateEvaluation.warnings, blockingReason: "Frente capturada. Remova a fotografia para continuar.")
                return
            }
            var record = PhotographRecord(id: draft.id, sessionID: draft.sessionID, order: draft.order)
            record.front.currentOriginalID = side == .front ? original.id : draft.frontOriginalID
            record.front.currentMasterID = side == .front ? master.id : draft.frontMasterID
            record.warnings = gateEvaluation.warnings
            if draft.backPolicy == .required {
                var back = SideRecord(photographID: draft.id, role: .back)
                back.currentOriginalID = side == .back ? original.id : draft.backOriginalID
                back.currentMasterID = side == .back ? master.id : draft.backMasterID
                record.back = back
            }
            _ = try store.commitPhotograph(record, assets: [original, master])
            capturedCount += 1
            stateMachine.sidePersisted(side: side); state = stateMachine.state
        } catch { stateMachine.fail(error.localizedDescription); state = stateMachine.state }
    }

    private func makeMasterData(from image: CGImage, observation: VNRectangleObservation?) throws -> Data {
        var correctedImage = CIImage(cgImage: image)
        if let observation {
            let extent = correctedImage.extent
            func point(_ normalized: CGPoint) -> CIVector { CIVector(x: extent.minX + normalized.x * extent.width, y: extent.minY + (1 - normalized.y) * extent.height) }
            let filter = CIFilter(name: "CIPerspectiveCorrection")
            filter?.setValue(correctedImage, forKey: kCIInputImageKey)
            filter?.setValue(point(observation.topLeft), forKey: "inputTopLeft")
            filter?.setValue(point(observation.topRight), forKey: "inputTopRight")
            filter?.setValue(point(observation.bottomRight), forKey: "inputBottomRight")
            filter?.setValue(point(observation.bottomLeft), forKey: "inputBottomLeft")
            correctedImage = filter?.outputImage ?? correctedImage
        }
        guard let correctedCGImage = CIContext().createCGImage(correctedImage, from: correctedImage.extent) else { throw CocoaError(.fileWriteUnknown) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("master-\(UUID().uuidString).heic")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, correctedCGImage, [kCGImagePropertyOrientation: 1] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        let data = try Data(contentsOf: url); try? FileManager.default.removeItem(at: url); return data
    }
}
