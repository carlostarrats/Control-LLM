//
//  ModelDownloadService.swift
//  Control LLM
//
//  Service for downloading models from Hugging Face
//

import Foundation
import Combine

@MainActor
class ModelDownloadService: ObservableObject {
    static let shared: ModelDownloadService = {
        removeLeftoverDownloads()
        return ModelDownloadService()
    }()

    /// A download that failed, was cancelled or was cut off by closing the app
    /// leaves its file in tmp, where the cleanup passes don't touch it. Called at
    /// launch, before each download starts and after one fails or is cancelled
    /// (only one download runs at a time, so nothing live is in tmp then).
    nonisolated static func removeLeftoverDownloads() {
        let tmp = FileManager.default.temporaryDirectory
        let files = (try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)) ?? []
        for file in files where DataCleanupManager.isModelDownload(file) {
            try? FileManager.default.removeItem(at: file)
        }
    }
    
    @Published var downloadProgress: [String: Double] = [:]
    @Published var downloadingModels: Set<String> = []
    @Published var queuedModels: [String] = []
    @Published var downloadErrors: [String: String] = [:]
    
    private var downloadTasks: [String: URLSessionTask] = [:]
    /// The current download attempt per model. Cancelling (or restarting) a
    /// model replaces or removes its token, so a superseded attempt's late
    /// completion is recognised and ignored instead of clearing the new
    /// attempt's state or starting the queue.
    private var activeDownloads: [String: UUID] = [:]
    private let session: URLSession
    private var cancellables = Set<AnyCancellable>()
    private var isProcessingQueue = false
    
    // MARK: - Model Configuration
    /// Built from ModelCatalog, which holds each model's file and fingerprint.
    private let modelConfigurations: [String: ModelDownloadConfig] = Dictionary(
        uniqueKeysWithValues: ModelCatalog.models.map { m in
            (m.key, ModelDownloadConfig(filename: m.filename, repository: m.repository,
                                        downloadURL: m.downloadURL, size: m.size, sha256: m.sha256))
        })

    /// Internal (not private) so tests can supply a stubbed session.
    init(session: URLSession = .shared) {
        self.session = session
    }
    
    // MARK: - Public Methods
    
    func getAvailableDownloadModels() -> [LLMModelInfo] {
        // Catalog order (smallest first), minus what's already installed.
        ModelCatalog.models
            .map { LLMModelInfo(filename: $0.key) }
            .filter { !$0.isAvailable }
    }
    
    func downloadModel(_ modelFilename: String) async throws {
        guard let config = modelConfigurations[modelFilename] else {
            throw ModelDownloadError.invalidModel
        }
        
        // Check if already downloading or queued
        if downloadingModels.contains(modelFilename) || queuedModels.contains(modelFilename) {
            return
        }
        
        // Check if already installed
        let modelInfo = LLMModelInfo(filename: modelFilename)
        if modelInfo.isAvailable {
            throw ModelDownloadError.alreadyInstalled
        }
        
        // If something is already downloading, add to queue
        if !downloadingModels.isEmpty {
            queuedModels.append(modelFilename)
            downloadErrors.removeValue(forKey: modelFilename)
            return
        }
        
        // Start download immediately
        await startDownload(config: config, modelFilename: modelFilename)
    }
    
    private func startDownload(config: ModelDownloadConfig, modelFilename: String) async {
        Self.removeLeftoverDownloads()
        let attempt = UUID()
        activeDownloads[modelFilename] = attempt
        downloadingModels.insert(modelFilename)
        downloadProgress[modelFilename] = 0.0
        downloadErrors.removeValue(forKey: modelFilename)
        
        do {
            try await performDownload(config: config, modelFilename: modelFilename, attempt: attempt)
            guard activeDownloads[modelFilename] == attempt else { return }
            activeDownloads.removeValue(forKey: modelFilename)
            
            // Download completed successfully
            downloadingModels.remove(modelFilename)
            downloadProgress.removeValue(forKey: modelFilename)
            
            // Play light haptic feedback for download completion
            await MainActor.run {
                HapticManager.shared.impact(style: .light)
            }
            
            // Refresh ModelManager to detect the new model
            await ModelManager.shared.refreshAvailableModels()
            
            // Process next in queue
            await processNextInQueue()
            
        } catch {
            // A cancelled (or since restarted) attempt: cancelDownload already
            // cleared its state and moved the queue on. Touch nothing.
            guard activeDownloads[modelFilename] == attempt else { return }
            activeDownloads.removeValue(forKey: modelFilename)
            // Download failed
            downloadingModels.remove(modelFilename)
            downloadProgress.removeValue(forKey: modelFilename)
            if !Self.isCancellation(error) {
                downloadErrors[modelFilename] = error.localizedDescription
            }
            Self.removeLeftoverDownloads()
            
            // Process next in queue even if this one failed
            await processNextInQueue()
        }
    }
    
    private func processNextInQueue() async {
        guard !queuedModels.isEmpty, downloadingModels.isEmpty else { return }
        
        let nextModel = queuedModels.removeFirst()
        
        guard let config = modelConfigurations[nextModel] else {
            // Skip invalid model and process next
            await processNextInQueue()
            return
        }
        
        await startDownload(config: config, modelFilename: nextModel)
    }
    
    func cancelDownload(_ modelFilename: String) {
        activeDownloads.removeValue(forKey: modelFilename)
        // If it's currently downloading
        if let task = downloadTasks[modelFilename] {
            task.cancel()
            downloadTasks.removeValue(forKey: modelFilename)
        }
        
        // Remove from downloading
        downloadingModels.remove(modelFilename)
        downloadProgress.removeValue(forKey: modelFilename)
        downloadErrors.removeValue(forKey: modelFilename)
        
        // Remove from queue if it's there
        if let index = queuedModels.firstIndex(of: modelFilename) {
            queuedModels.remove(at: index)
        }
        
        // If we cancelled a downloading model, process next in queue
        if downloadingModels.isEmpty {
            Task {
                await processNextInQueue()
            }
            // The cancelled task's partial file stays in tmp; clear it once the
            // task has wound down, if no other download has started since.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.downloadingModels.isEmpty else { return }
                Self.removeLeftoverDownloads()
            }
        }
    }
    
    func isDownloading(_ modelFilename: String) -> Bool {
        return downloadingModels.contains(modelFilename)
    }
    
    func isQueued(_ modelFilename: String) -> Bool {
        return queuedModels.contains(modelFilename)
    }
    
    func getDownloadProgress(_ modelFilename: String) -> Double {
        return downloadProgress[modelFilename] ?? 0.0
    }
    
    func getDownloadError(_ modelFilename: String) -> String? {
        return downloadErrors[modelFilename]
    }
    
    // MARK: - Private Methods
    
    nonisolated static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }
    
    private func performDownload(config: ModelDownloadConfig, modelFilename: String, attempt: UUID) async throws {
        guard let url = URL(string: config.downloadURL) else {
            throw ModelDownloadError.invalidURL
        }
        
        
        // Create destination URL in Documents/Models directory
        let documentsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let modelsDir = documentsDir.appendingPathComponent("Models", isDirectory: true)
        
        // Create Models directory if it doesn't exist
        try FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        
        let destinationURL = modelsDir.appendingPathComponent(config.filename)
        
        // Remove existing file if it exists
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        
        // Stream the download straight to disk. Never buffer the whole (multi-GB) model in RAM.
        let (tempFileURL, response) = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(URL, URLResponse?), Error>) in
            let task = session.downloadTask(with: url) { location, response, error in
                if let error = error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let location = location else {
                    continuation.resume(throwing: ModelDownloadError.downloadFailed("No file received"))
                    return
                }
                // `location` is deleted as soon as this handler returns, so move it out synchronously.
                let staged = FileManager.default.temporaryDirectory.appendingPathComponent("ModelDownload-" + UUID().uuidString)
                do {
                    try FileManager.default.moveItem(at: location, to: staged)
                    continuation.resume(returning: (staged, response))
                } catch {
                    continuation.resume(throwing: error)
                }
            }

            // Store task for potential cancellation
            downloadTasks[modelFilename] = task

            // Start download
            task.resume()

            // Monitor progress
            Task {
                await monitorDownloadProgress(task: task, modelFilename: modelFilename)
            }
        }

        // Cancelled after the bytes arrived: don't install the file.
        guard activeDownloads[modelFilename] == attempt else {
            try? FileManager.default.removeItem(at: tempFileURL)
            throw CancellationError()
        }

        // Check response
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            try? FileManager.default.removeItem(at: tempFileURL)
            throw ModelDownloadError.downloadFailed("Download failed with invalid response")
        }

        // Check the file against Hugging Face's fingerprint before installing it.
        if let expected = config.sha256 {
            let actual: String
            do {
                actual = try await Task.detached(priority: .utility) {
                    try ModelValidationService.sha256Hex(ofFileAt: tempFileURL)
                }.value
            } catch {
                try? FileManager.default.removeItem(at: tempFileURL)
                throw error
            }
            guard actual == expected else {
                try? FileManager.default.removeItem(at: tempFileURL)
                throw ModelDownloadError.downloadFailed("The file didn't match its published fingerprint")
            }
        }

        // Cancelled during the fingerprint check (several seconds on a large
        // file): still don't install it.
        guard activeDownloads[modelFilename] == attempt else {
            try? FileManager.default.removeItem(at: tempFileURL)
            throw CancellationError()
        }

        // Move the completed file into place (a local filesystem move, no RAM blowup)
        do {
            try FileManager.default.moveItem(at: tempFileURL, to: destinationURL)
        } catch {
            try? FileManager.default.removeItem(at: tempFileURL)
            throw error
        }
    }
    
    private func monitorDownloadProgress(task: URLSessionTask, modelFilename: String) async {
        // `progress.isFinished` never turns true for a download task with a
        // completion handler, so watch the task's state instead, and stop as
        // soon as the download is cancelled or replaced.
        let attempt = activeDownloads[modelFilename]
        while task.state == .running, attempt != nil, activeDownloads[modelFilename] == attempt {
            let fraction = task.progress.fractionCompleted
            if downloadProgress[modelFilename] != fraction {
                downloadProgress[modelFilename] = fraction
            }
            try? await Task.sleep(nanoseconds: 250_000_000) // 4 updates a second is plenty for a progress bar
        }
        
        // Clean up task reference, unless a newer attempt has replaced it
        if downloadTasks[modelFilename] === task {
            downloadTasks.removeValue(forKey: modelFilename)
        }
    }
    
}

// MARK: - Supporting Types

struct ModelDownloadConfig {
    let filename: String
    let repository: String
    let downloadURL: String
    let size: String
    /// Hugging Face's published SHA-256 for the file; nil skips the check.
    var sha256: String? = nil
}

enum ModelDownloadError: LocalizedError {
    case invalidModel
    case alreadyInstalled
    case invalidURL
    case downloadFailed(String)
    
    var errorDescription: String? {
        switch self {
        case .invalidModel:
            return "Invalid model specified"
        case .alreadyInstalled:
            return "Model is already installed"
        case .invalidURL:
            return "Invalid download URL"
        case .downloadFailed(let message):
            return "Download failed: \(message)"
        }
    }
}
