//
//  ReportPage.swift
//  Control LLM
//
//  The "Report an answer" web page (a Cloudflare Worker, source in
//  report-form/ at the repo root). Reports are emailed to the developer;
//  the address is never in the app or the page. Only the model's name is
//  passed along, so the form can fill it in.
//

import UIKit

enum ReportPage {
    static let url = URL(string: "https://control-report.lineform.workers.dev/")!

    @MainActor
    static func open() {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        if let model = ModelManager.shared.selectedModel?.displayName {
            parts.queryItems = [URLQueryItem(name: "model", value: model)]
        }
        UIApplication.shared.open(parts.url ?? url)
    }
}
