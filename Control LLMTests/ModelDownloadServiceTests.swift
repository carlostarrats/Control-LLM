//
//  ModelDownloadServiceTests.swift
//  Control LLMTests
//
//  A user-cancelled download must not be reported as a failed one.
//

import Foundation
import Testing
@testable import Control_LLM

struct ModelDownloadServiceTests {

    @Test func cancelledDownloadsAreRecognised() {
        #expect(ModelDownloadService.isCancellation(URLError(.cancelled)))
        #expect(ModelDownloadService.isCancellation(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)))
        #expect(ModelDownloadService.isCancellation(CancellationError()))
    }

    @Test func realFailuresAreStillReported() {
        #expect(!ModelDownloadService.isCancellation(URLError(.notConnectedToInternet)))
        #expect(!ModelDownloadService.isCancellation(ModelDownloadError.downloadFailed("x")))
    }
}
