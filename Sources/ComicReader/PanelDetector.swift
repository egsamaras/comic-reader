import Foundation
import CoreGraphics
import ComicCore

/// The one panel model the app keeps loaded. Loads in the background the first time panels are needed.
final class PanelDetector: @unchecked Sendable {
    static let shared = PanelDetector()
    struct Missing: LocalizedError { var errorDescription: String? { "The panel detector is missing from the app. Build it again with scripts/build-app.sh." } }

    private let lock = NSLock()
    private var loaded: Result<ModelDetector, Error>?

    /// Called from the background; the first call waits for the model to load.
    func detect(_ image: CGImage) throws -> PanelResult {
        let model = try lock.withLock {
            if loaded == nil {
                loaded = Result {
                    guard let url = Bundle.main.url(forResource: "manga-panel-rfdetr-med-576-fp16", withExtension: "mlmodelc") else { throw Missing() }
                    return try ModelDetector(package: url)
                }
            }
            return try loaded!.get()
        }
        return try model.detect(image)
    }
    /// Why the model could not be loaded, if it could not.
    var problem: String? { lock.withLock { if case .failure(let e) = loaded { e.localizedDescription } else { nil } } }
}
