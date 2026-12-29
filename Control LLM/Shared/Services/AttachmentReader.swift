//
//  AttachmentReader.swift
//  Control LLM
//
//  Turns a picked file or photo into plain text the model can read, on the
//  phone: PDFs (with text recognition for scanned pages), plain text,
//  Markdown, CSV, JSON, RTF, and photos or screenshots with text in them.
//  The models here read text only, so a picture with no text in it is refused
//  rather than passed on as nothing.
//
//  The whole text is kept (up to `maxCharacters`, about 150 pages) while the
//  file is attached; for each question DocumentExcerpt picks the parts that
//  fit beside it in the model's window. `wasShortened`: the file was longer
//  than that, or a scan had more pages than text recognition reads.
//

import Foundation
import PDFKit
import Vision
import ImageIO
import UniformTypeIdentifiers

struct AttachedFile: Equatable, Sendable {
    let name: String
    let text: String
    let wasShortened: Bool
    /// Longer than one question's share: each question gets chosen parts.
    /// Counted once here, not on every redraw of the input bar.
    let isLong: Bool

    init(name: String, text: String, wasShortened: Bool) {
        self.name = name
        self.text = text
        self.wasShortened = wasShortened
        self.isLong = text.count > DocumentExcerpt.budget
    }
}

enum AttachmentReader {
    /// About 150 pages: kept in memory while attached (well under 1 MB).
    static let maxCharacters = 400_000
    static let maxFileBytes = 50 * 1024 * 1024
    /// Scanned PDFs: how many pages to run text recognition on.
    static let maxScannedPages = 12

    static let contentTypes: [UTType] = [
        .pdf, .plainText, .utf8PlainText, .text, .rtf, .commaSeparatedText, .json, .image,
        UTType("net.daringfireball.markdown"),
    ].compactMap { $0 }

    enum Failure: LocalizedError {
        case tooLarge, unreadable, noText, noTextInImage

        var errorDescription: String? {
            switch self {
            case .tooLarge: return NSLocalizedString("This file is too large (50 MB at most).", comment: "")
            case .unreadable: return NSLocalizedString("This file can't be read.", comment: "")
            case .noText: return NSLocalizedString("No text found in this file.", comment: "")
            case .noTextInImage: return NSLocalizedString("No text found in this image. The models read text, not pictures.", comment: "")
            }
        }
    }

    // MARK: - Entry points

    /// Reads a file picked in Files. Runs off the main thread.
    static func read(fileAt url: URL) async throws -> AttachedFile {
        try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= maxFileBytes else { throw Failure.tooLarge }

            let type = UTType(filenameExtension: url.pathExtension) ?? .data
            let text: String
            var cut = false
            if type.conforms(to: .pdf) {
                (text, cut) = try readPDF(url)
            } else if type.conforms(to: .image) {
                guard let data = try? Data(contentsOf: url) else { throw Failure.unreadable }
                text = try recognizeText(inImageData: data)
            } else if type.conforms(to: .rtf) {
                guard let s = try? NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                      documentAttributes: nil).string else { throw Failure.unreadable }
                text = s
            } else {
                text = try readPlainText(url)
            }
            return try finish(name: url.lastPathComponent, text: text, alreadyCut: cut)
        }.value
    }

    /// Reads a photo picked from the library.
    static func read(imageData: Data, name: String) async throws -> AttachedFile {
        guard imageData.count <= maxFileBytes else { throw Failure.tooLarge }
        return try await Task.detached(priority: .userInitiated) {
            try finish(name: name, text: try recognizeText(inImageData: imageData))
        }.value
    }

    // MARK: - Readers

    private static func readPlainText(_ url: URL) throws -> String {
        guard let data = try? Data(contentsOf: url) else { throw Failure.unreadable }
        if let s = String(data: data, encoding: .utf8) { return s }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let s = String(data: data, encoding: .utf16) { return s }
        // Older 8-bit text (Windows, Mac Roman) has no NUL bytes and few
        // control characters; anything else is a binary file picked as text,
        // refused rather than shown as garbage.
        let controls = data.filter { $0 < 0x09 || ($0 > 0x0D && $0 < 0x20) }.count
        if !data.contains(0), controls * 100 <= data.count, let s = String(data: data, encoding: .windowsCP1252) { return s }
        throw Failure.unreadable
    }

    /// PDF text, each page after a "[Page N]" line so answers can cite pages.
    private static func readPDF(_ url: URL) throws -> (text: String, cut: Bool) {
        guard let pdf = PDFDocument(url: url) else { throw Failure.unreadable }
        guard !pdf.isLocked else { throw Failure.unreadable }

        var text = ""
        var letters = 0
        for i in 0..<pdf.pageCount {
            guard let page = pdf.page(at: i), let s = page.string,
                  !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            text += "[Page \(i + 1)]\n" + s + "\n\n"
            letters += s.count
            if text.count > maxCharacters { break }
        }
        if letters >= 20 { return (text, false) }

        // No text layer: a scan. Recognize the text on the first pages.
        var scanned = ""
        for i in 0..<min(pdf.pageCount, maxScannedPages) {
            guard let page = pdf.page(at: i) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            let scale = 2000 / max(bounds.width, bounds.height, 1)
            let image = page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
            if let cg = image.cgImage {
                let s = recognizeText(in: cg, orientation: .up)
                if !s.isEmpty { scanned += "[Page \(i + 1)]\n" + s + "\n\n" }
            }
        }
        return (scanned, pdf.pageCount > maxScannedPages)
    }

    private static func recognizeText(inImageData data: Data) throws -> String {
        // Decoded at most 3,000 px on the long side, already turned upright: a
        // 48 MP photo would otherwise take about 190 MB next to a loaded model.
        // That's still plenty for reading text.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3000,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw Failure.unreadable }
        let text = recognizeText(in: image, orientation: .up)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.noTextInImage }
        return text
    }

    private static func recognizeText(in image: CGImage, orientation: CGImagePropertyOrientation) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation)
        try? handler.perform([request])
        return (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    // MARK: - Shared

    static func finish(name: String, text: String, alreadyCut: Bool = false) throws -> AttachedFile {
        let cleaned = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\u{0}", with: "")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.replacingOccurrences(of: #"\[Page \d+\]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.noText }
        if cleaned.count <= maxCharacters {
            return AttachedFile(name: name, text: cleaned, wasShortened: alreadyCut)
        }
        return AttachedFile(name: name, text: String(cleaned.prefix(maxCharacters)), wasShortened: true)
    }
}
