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
//  Text is cut to `maxCharacters` so the file, the question and the answer fit
//  in the model's context window; `wasShortened` tells the user only the first
//  part was read. LLMService trims further by tokens if needed.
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
}

enum AttachmentReader {
    /// About 3,000 tokens of English: what fits beside a question and answer
    /// in the 4,096-token window.
    static let maxCharacters = 12_000
    static let maxFileBytes = 50 * 1024 * 1024
    /// Scanned PDFs: how many pages to run text recognition on.
    static let maxScannedPages = 8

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
            if type.conforms(to: .pdf) {
                text = try readPDF(url)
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
            return try finish(name: url.lastPathComponent, text: text)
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

    private static func readPDF(_ url: URL) throws -> String {
        guard let pdf = PDFDocument(url: url) else { throw Failure.unreadable }
        guard !pdf.isLocked else { throw Failure.unreadable }

        var text = ""
        for i in 0..<pdf.pageCount {
            guard let page = pdf.page(at: i) else { continue }
            if let s = page.string { text += s + "\n\n" }
            if text.count > maxCharacters { break }
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 20 { return text }

        // No text layer: a scan. Recognize the text on the first pages.
        var scanned = ""
        for i in 0..<min(pdf.pageCount, maxScannedPages) {
            guard let page = pdf.page(at: i) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            let scale = 2000 / max(bounds.width, bounds.height, 1)
            let image = page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
            if let cg = image.cgImage { scanned += recognizeText(in: cg, orientation: .up) + "\n\n" }
            if scanned.count > maxCharacters { break }
        }
        return scanned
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

    static func finish(name: String, text: String) throws -> AttachedFile {
        let cleaned = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\u{0}", with: "")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw Failure.noText }
        if cleaned.count <= maxCharacters {
            return AttachedFile(name: name, text: cleaned, wasShortened: false)
        }
        return AttachedFile(name: name, text: String(cleaned.prefix(maxCharacters)), wasShortened: true)
    }
}
