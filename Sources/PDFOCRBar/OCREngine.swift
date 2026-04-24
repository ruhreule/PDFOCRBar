import AppKit
import Vision
import PDFKit

final class OCREngine: @unchecked Sendable {

    static let shared = OCREngine()

    private let queue = DispatchQueue(label: "de.barann.pdfocr", qos: .userInitiated)
    private let renderScale: CGFloat = 2.0

    // MARK: - Public

    /// Returns the finished PDF as Data. The caller writes it via NSSavePanel.
    func process(url: URL) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let data = try self.pipeline(url: url)
                    continuation.resume(returning: data)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Pipeline

    private func pipeline(url: URL) throws -> Data {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        guard
            let cgDoc  = CGPDFDocument(url as CFURL),
            let pdfDoc = PDFDocument(url: url),
            cgDoc.numberOfPages > 0
        else { throw Err.cannotOpen }

        let outputData = NSMutableData()

        guard let consumer = CGDataConsumer(data: outputData as CFMutableData) else {
            throw Err.cannotOpen
        }

        // nil mediaBox: each page specifies its own via beginPDFPage dictionary.
        guard let pdfCtx = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw Err.cannotOpen
        }

        for i in 1 ... cgDoc.numberOfPages {
            guard let cgPage = cgDoc.page(at: i) else { continue }
            var box = cgPage.getBoxRect(.mediaBox)

            // Pass the page's own MediaBox so mixed-size documents work correctly.
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
            pdfCtx.beginPDFPage(
                [kCGPDFContextMediaBox: boxData] as CFDictionary
            )

            if let existing = pdfDoc.page(at: i - 1), existing.hasSelectableText {
                // Copy original page content verbatim (text already present).
                pdfCtx.drawPDFPage(cgPage)
            } else {
                let image = try render(cgPage)
                let hits  = try recognize(image)
                drawSearchablePage(pdfCtx, cgPage: cgPage, hits: hits, box: box)
            }

            pdfCtx.endPDFPage()
        }

        // closePDF() flushes all pending data to the consumer before we read it.
        pdfCtx.closePDF()
        return outputData as Data
    }

    // MARK: - Rendering (CGPDFPage → CGImage)

    private func render(_ page: CGPDFPage) throws -> CGImage {
        let box = page.getBoxRect(.mediaBox)
        let w   = Int(box.width  * renderScale)
        let h   = Int(box.height * renderScale)

        guard let ctx = CGContext(
            data: nil, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw Err.renderFailed }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        // Both CGContext (math) and PDF use y=0 at the bottom → no flip needed.
        // Just scale so 1 PDF point = renderScale pixels.
        ctx.scaleBy(x: renderScale, y: renderScale)
        ctx.drawPDFPage(page)

        guard let image = ctx.makeImage() else { throw Err.renderFailed }
        return image
    }

    // MARK: - Recognition (CGImage → [VNRecognizedTextObservation])

    private func recognize(_ image: CGImage) throws -> [VNRecognizedTextObservation] {
        var hits   = [VNRecognizedTextObservation]()
        var thrown: Error?

        let req = VNRecognizeTextRequest { req, err in
            if let err { thrown = err; return }
            hits = req.results as? [VNRecognizedTextObservation] ?? []
        }
        req.recognitionLevel = .accurate
        // usesLanguageCorrection loads NaturalLanguage models for every system
        // locale, which logs "Locale not supported" for uninstalled languages.
        req.usesLanguageCorrection = false
        if #available(macOS 13, *) {
            // Auto-detect: handles any language without a fixed list.
            req.automaticallyDetectsLanguage = true
        } else {
            req.recognitionLanguages = ["de-DE", "en-US"]
        }

        // perform() is synchronous; the completion block fires on this thread.
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
        if let thrown { throw thrown }
        return hits
    }

    // MARK: - Draw searchable page into an existing PDF context

    private func drawSearchablePage(
        _ ctx: CGContext,
        cgPage: CGPDFPage,
        hits:   [VNRecognizedTextObservation],
        box:    CGRect
    ) {
        // ── Vector/image layer ───────────────────────────────────────────────
        // Draw the original PDF page — preserves vectors, fonts, and correct
        // orientation without any coordinate-system transforms.
        ctx.drawPDFPage(cgPage)

        // ── Invisible text layer ─────────────────────────────────────────────
        // Vision normalized boxes: (0,0) = bottom-left, matching PDF origin.
        ctx.setTextDrawingMode(.invisible)

        for obs in hits {
            guard let text = obs.topCandidates(1).first?.string else { continue }

            let b    = obs.boundingBox
            let fh   = max(b.height * box.height, 1)
            let font = CTFontCreateWithName("Helvetica" as CFString, fh, nil)
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: text, attributes: [.font: font])
            )

            ctx.textPosition = CGPoint(x: b.minX * box.width, y: b.minY * box.height)
            CTLineDraw(line, ctx)
        }
    }

    // MARK: - Errors

    enum Err: LocalizedError {
        case cannotOpen, renderFailed

        var errorDescription: String? {
            switch self {
            case .cannotOpen:   "PDF konnte nicht geöffnet werden."
            case .renderFailed: "Seite konnte nicht gerendert werden."
            }
        }
    }
}

// MARK: - PDFPage helper

private extension PDFPage {
    var hasSelectableText: Bool {
        guard let s = string else { return false }
        return !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
