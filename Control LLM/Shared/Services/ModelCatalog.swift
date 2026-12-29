//
//  ModelCatalog.swift
//  Control LLM
//
//  The models offered for download. Each is the smallest file of that model
//  that keeps its quality: Liquid AI's own QAD builds (trained to survive 4-bit),
//  IBM's and the llama.cpp team's (ggml-org) own files, and unsloth's where the
//  maker publishes none. sha256 is the fingerprint Hugging Face lists for the
//  file; a download that doesn't match is deleted.
//
//  Models needing a newer engine than b13759 (Vendor/llama) won't load.
//
//  Before adding or changing a model here, run the conversation benchmark for
//  it and make sure it passes (see "Adding or changing a model" in AGENTS.md).
//

import Foundation

struct CatalogModel {
    /// File name without ".gguf"; also the model's id across the app.
    let key: String
    let name: String
    let provider: String
    let description: String
    let size: String
    let repository: String
    let sha256: String

    var filename: String { key + ".gguf" }
    var downloadURL: String { "https://huggingface.co/\(repository)/resolve/main/\(filename)" }
}

enum ModelCatalog {
    /// Smallest first, which is also the order Settings lists them in.
    static let models: [CatalogModel] = [
        CatalogModel(
            key: "LFM2.5-1.2B-Instruct-QAD-Q4_0", name: "LFM2.5 1.2B", provider: "Liquid AI",
            description: NSLocalizedString("Fastest and smallest. Good for everyday questions", comment: ""),
            size: "0.70 GB", repository: "LiquidAI/LFM2.5-1.2B-Instruct-GGUF",
            sha256: "bb741ebb106d543e9de114b843a3d3d73d51c74b5801e69da2abde821a0cb3e1"),
        CatalogModel(
            key: "LFM3-1.7B-QAD-Q4_0", name: "LFM3 1.7B", provider: "Liquid AI",
            description: NSLocalizedString("Very strong for its size. Follows instructions closely | 16 languages", comment: ""),
            size: "1.05 GB", repository: "LiquidAI/LFM3-1.7B-GGUF",
            sha256: "43a7d09a0e9cba91b63eb7052488b9564569bddfd65754d2e426465e572a7452"),
        CatalogModel(
            key: "Qwen3.5-2B-IQ4_XS", name: "Qwen3.5 2B", provider: "Alibaba",
            description: NSLocalizedString("Reasoning, coding and many languages", comment: ""),
            size: "1.17 GB", repository: "unsloth/Qwen3.5-2B-GGUF",
            sha256: "3639f34b5ca22aa1c51f3616566eae8c355111554f6924ad97ee2652ed11c1cd"),
        CatalogModel(
            key: "LFM2.5-2.6B-QAD-Q4_0", name: "LFM2.5 2.6B", provider: "Liquid AI",
            description: NSLocalizedString("More knowledge than the 1.2B, still quick", comment: ""),
            size: "1.59 GB", repository: "LiquidAI/LFM2.5-2.6B-GGUF",
            sha256: "a247afd6414918eac8e520a9e6137dc271235461ecbe1180462221d5b8d40b03"),
        CatalogModel(
            key: "SmolLM3-Q4_K_M", name: "SmolLM3 3B", provider: "Hugging Face",
            description: NSLocalizedString("Fully open model with long answers and good writing", comment: ""),
            size: "1.92 GB", repository: "ggml-org/SmolLM3-3B-GGUF",
            sha256: "8334b850b7bd46238c16b0c550df2138f0889bf433809008cc17a8b05761863e"),
        CatalogModel(
            key: "granite-4.2-3b-Q4_K_S", name: "Granite 4.2 3B", provider: "IBM",
            description: NSLocalizedString("Strongest reasoning and math here | 12 languages", comment: ""),
            size: "2.14 GB", repository: "ibm-granite/granite-4.2-3b-GGUF",
            sha256: "2719546cd7202b70099aa6b9e03b4d4d69851bef12089bcf5c351a72b61a1de9"),
        CatalogModel(
            key: "gemma-4-E2B-it-Q4_0", name: "Gemma 4 E2B", provider: "Google",
            description: NSLocalizedString("Google's newest small model. Best on phones with 8 GB of memory or more", comment: ""),
            size: "2.84 GB", repository: "ggml-org/gemma-4-E2B-it-GGUF",
            sha256: "8e30dff3ac4c8434c49a7036fa15564bdbb6044e42bf04550bf1a096ad7e6a52"),
    ]

    static func model(_ key: String) -> CatalogModel? {
        models.first { $0.key == key }
    }
}
