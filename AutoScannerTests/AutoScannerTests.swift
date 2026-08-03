import XCTest

final class AutoScannerTests: XCTestCase {
    func testGateProfileRequiresContiguousStableWindow() {
        var evaluator = CaptureGateEvaluator(profile: .supported)
        for index in 0..<8 {
            let sample = CaptureGateSample(timestamp: Double(index) * 0.06, rectangleConfidence: 0.95, rectangleAreaRatio: 0.5, cornerJitter: 0.001, rotationRate: 0.01, userAcceleration: 0.01, sharpnessRatio: 0.9)
            let result = evaluator.append(sample)
            if index < 7 { XCTAssertFalse(result.automaticReady) }
        }
        XCTAssertTrue(evaluator.append(CaptureGateSample(timestamp: 0.48, rectangleConfidence: 0.95, rectangleAreaRatio: 0.5, cornerJitter: 0.001, rotationRate: 0.01, userAcceleration: 0.01, sharpnessRatio: 0.9)).automaticReady)
    }

    func testGateWarningsDoNotBecomeRigidFailuresUntilClippingIsSevere() {
        var evaluator = CaptureGateEvaluator(profile: .supported)
        let result = evaluator.append(CaptureGateSample(rectangleConfidence: 0.95, rectangleAreaRatio: 0.5, cornerJitter: 0.001, rotationRate: 0.01, userAcceleration: 0.01, sharpnessRatio: 0.5, highlightClipRatio: 0.005))
        XCTAssertTrue(result.rigidReady)
        XCTAssertTrue(result.warnings.contains("nitidez"))
        XCTAssertFalse(result.automaticReady)
    }

    func testBackToggleIsFrozenAfterFrontStarts() {
        let machine = CaptureStateMachine()
        machine.evaluate(side: .front); machine.beginCapture(side: .front); machine.setBackPolicy(.required)
        machine.sidePersisted(side: .front)
        XCTAssertEqual(machine.state, .completed)
    }

    func testRequiredBackCaptureHasExplicitRemovalCheckpoint() {
        let machine = CaptureStateMachine(backPolicy: .required)
        machine.evaluate(side: .front); machine.beginCapture(side: .front); machine.sidePersisted(side: .front)
        XCTAssertEqual(machine.state, .awaitingRemoval(side: .front))
        machine.removalObserved(side: .front)
        XCTAssertEqual(machine.state, .awaitingBackPlacement)
        machine.evaluate(side: .back); machine.beginCapture(side: .back); machine.sidePersisted(side: .back)
        XCTAssertEqual(machine.state, .awaitingRemoval(side: .back))
    }

    func testRoleSwapPreservesStableSideIdentities() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LocalLibraryStore(fileURL: root.appendingPathComponent("library.json"))
        let session = try store.createSession(backPolicy: .required)
        var photo = PhotographRecord(sessionID: session.id, order: 1)
        var back = SideRecord(photographID: photo.id, role: .back)
        let frontOriginal = AssetMetadata(kind: .original, mediaType: "public.heic", byteCount: 1, pixelWidth: 1, pixelHeight: 1, sha256: PayloadIntegrity.sha256(data: Data([1])), sideID: photo.front.id)
        let frontMaster = AssetMetadata(kind: .master, mediaType: "public.heic", byteCount: 1, pixelWidth: 1, pixelHeight: 1, sha256: PayloadIntegrity.sha256(data: Data([1])), parentAssetID: frontOriginal.id, sideID: photo.front.id)
        let backOriginal = AssetMetadata(kind: .original, mediaType: "public.heic", byteCount: 1, pixelWidth: 1, pixelHeight: 1, sha256: PayloadIntegrity.sha256(data: Data([2])), sideID: back.id)
        let backMaster = AssetMetadata(kind: .master, mediaType: "public.heic", byteCount: 1, pixelWidth: 1, pixelHeight: 1, sha256: PayloadIntegrity.sha256(data: Data([2])), parentAssetID: backOriginal.id, sideID: back.id)
        photo.front.currentOriginalID = frontOriginal.id; photo.front.currentMasterID = frontMaster.id; back.currentOriginalID = backOriginal.id; back.currentMasterID = backMaster.id; photo.back = back
        try store.commitPhotograph(photo, assets: [frontOriginal, frontMaster, backOriginal, backMaster]); try store.swapSides(photographID: photo.id)
        let swapped = try XCTUnwrap(store.snapshot.photographs.first)
        XCTAssertEqual(swapped.front.id, back.id); XCTAssertEqual(swapped.back?.id, photo.front.id); XCTAssertEqual(swapped.front.role, .front); XCTAssertEqual(swapped.back?.role, .back)
    }

    func testAtomicAssetFileIntegrityRejectsCorruption() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = try AssetFileStore(rootURL: root)
        let asset = AssetMetadata(kind: .original, mediaType: "public.heic", byteCount: 3, pixelWidth: 1, pixelHeight: 1, sha256: PayloadIntegrity.sha256(data: Data([1, 2, 3])), sideID: UUID())
        _ = try files.write(data: Data([1, 2, 3]), for: asset)
        try Data([9]).write(to: files.url(for: asset))
        XCTAssertThrowsError(try files.data(for: asset))
    }
}
