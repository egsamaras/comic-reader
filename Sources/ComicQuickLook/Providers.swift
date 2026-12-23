import QuickLookThumbnailing
import QuickLookUI
import UniformTypeIdentifiers
import ComicCore

// Only the cover is ever read, so a 1 GB comic is as quick as a small one.

@objc(ComicThumbnailProvider)
final class ComicThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        let most = request.maximumSize, k = request.scale
        do {
            guard let cover = try Comic(url: request.fileURL).cover(fitting: CGSize(width: most.width * k, height: most.height * k)) else { throw ComicError.noPages }
            let fit = min(most.width / cover.pageSize.width, most.height / cover.pageSize.height)
            let size = CGSize(width: max(1, (cover.pageSize.width * fit).rounded(.down)), height: max(1, (cover.pageSize.height * fit).rounded(.down)))
            handler(QLThumbnailReply(contextSize: size) { (c: CGContext) in
                // The context is in pixels, however large the points asked for.
                c.interpolationQuality = .high
                c.draw(cover.image, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
                return true
            }, nil)
        } catch { handler(nil, error) }
    }
}

@objc(ComicPreviewProvider)
final class ComicPreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let comic = try Comic(url: request.fileURL)
        guard let cover = comic.cover(fitting: CGSize(width: 3200, height: 2200)), let jpeg = cover.jpeg() else { throw ComicError.noPages }
        let k = min(1600 / cover.pageSize.width, 1100 / cover.pageSize.height)
        let reply = QLPreviewReply(dataOfContentType: .jpeg, contentSize: CGSize(width: cover.pageSize.width * k, height: cover.pageSize.height * k)) { _ in jpeg }
        reply.title = "\(comic.title) (\(comic.pages.count) \(comic.pages.count == 1 ? "page" : "pages"))"
        return reply
    }
}
