//
//  ModelDownloadServiceTests.swift
//  Control LLMTests
//
//  A user-cancelled download must not be reported as a failed one, and its
//  late completion must not disturb a download started after it.
//

import Foundation
import Testing
@testable import Control_LLM

/// Accepts every request and never answers, so a download stays in flight
/// until it is cancelled.
final class HangingURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var _starts = 0
    static var starts: Int { lock.withLock { _starts } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.lock.withLock { Self._starts += 1 } }
    override func stopLoading() {}
}

@MainActor
private func makeDownloadService() -> ModelDownloadService {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [HangingURLProtocol.self]
    return ModelDownloadService(session: URLSession(configuration: configuration))
}

@MainActor
@Suite(.serialized)
struct ModelDownloadServiceTests {
    private let model = ModelCatalog.models[0].key

    @Test func cancelledDownloadsAreRecognised() {
        #expect(ModelDownloadService.isCancellation(URLError(.cancelled)))
        #expect(ModelDownloadService.isCancellation(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)))
        #expect(ModelDownloadService.isCancellation(CancellationError()))
    }

    @Test func realFailuresAreStillReported() {
        #expect(!ModelDownloadService.isCancellation(URLError(.notConnectedToInternet)))
        #expect(!ModelDownloadService.isCancellation(ModelDownloadError.downloadFailed("x")))
    }

    @Test func cancellingADownloadLeavesNoError() async {
        let service = makeDownloadService()
        let startsBefore = HangingURLProtocol.starts
        let download = Task { try await service.downloadModel(model) }
        await waitUntil("request sent") { HangingURLProtocol.starts > startsBefore }

        service.cancelDownload(model)
        try? await download.value

        #expect(service.downloadErrors.isEmpty)
        #expect(!service.isDownloading(model))
        #expect(service.downloadProgress.isEmpty)
    }

    @Test func lateCompletionOfACancelledDownloadLeavesTheRestartAlone() async throws {
        let service = makeDownloadService()
        let startsBefore = HangingURLProtocol.starts
        let first = Task { try await service.downloadModel(model) }
        await waitUntil("first request sent") { HangingURLProtocol.starts > startsBefore }

        // Cancel and immediately start the same model again; the first
        // attempt's cancellation arrives after the restart.
        service.cancelDownload(model)
        let second = Task { try await service.downloadModel(model) }
        try? await first.value
        await waitUntil("second request sent") { HangingURLProtocol.starts > startsBefore + 1 }
        try await Task.sleep(nanoseconds: 200_000_000)

        #expect(service.isDownloading(model), "the stale completion must not end the new download")
        #expect(service.downloadErrors.isEmpty)

        service.cancelDownload(model)
        try? await second.value
        #expect(!service.isDownloading(model))
        #expect(service.downloadErrors.isEmpty)
    }
}
