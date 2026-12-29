//
//  AppEnvironment.swift
//  Control LLM
//

import Foundation

enum AppEnvironment {
    /// True when the app is hosting unit tests. The app then doesn't load a
    /// model on its own, so it can't swap the model a test is using.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
}
