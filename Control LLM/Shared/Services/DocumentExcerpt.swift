//
//  DocumentExcerpt.swift
//  Control LLM
//
//  The models have room for about 3,000 tokens of file beside a question and
//  its answer, so a long file can't be sent whole. The whole file's text is
//  kept while it's attached, and for each question this picks the passages
//  that best match it, on the phone and without running the model: the file's
//  start, then the passages sharing the most (rarer) words with the question,
//  in their original order and with their page numbers. A request to
//  summarize, or a question with no useful words, gets passages spread evenly
//  across the whole file instead.
//

import Foundation

enum DocumentExcerpt {
    /// Characters of file sent with a question (about 3,000 tokens of English).
    static let budget = 12_000
    /// Passage size: a few paragraphs.
    static let passageSize = 900

    struct Passage {
        let page: Int?
        let text: String
    }

    enum Kind: Equatable {
        case whole      // the file fits
        case matches    // the start plus the passages that match the question
        case samples    // passages spread across the file (summaries, no matches)
    }

    /// The text to send: the whole file if it fits, otherwise chosen passages,
    /// never more than `budget` characters.
    static func select(from text: String, question: String, budget: Int = budget) -> (text: String, kind: Kind) {
        let plain = text.replacingOccurrences(of: #"(?m)^\[Page \d+\]\n"#, with: "", options: .regularExpression)
        guard text.count > budget else { return (plain, .whole) }
        let passages = split(text)
        guard passages.count > 1 else { return (String(plain.prefix(budget)), .samples) }

        // "page 12", "página 12", "p. 12": that page comes first.
        let pages = requestedPages(question)
        var terms = keywords(question)
        for n in pages { terms.remove(String(n)) }
        // The asking words ("summarize pages 3 through 5") aren't what to look for.
        if !pages.isEmpty { terms.subtract(summaryWords.union(Set(["pages", "pagina", "throug", "thru", "hasta", "from", "desde", "jusqu",
            "depuis", "partir", "entre", "between", "until", "starti", "start", "begin", "after", "before", "apres",
            "avant", "antes", "despue", "inclus", "includ", "beginning"].map { String($0.prefix(6)) }))) }
        let pageFirst = passages.indices.filter { passages[$0].page.map(pages.contains) ?? false }
        let summary = isSummaryRequest(question)

        var kind = Kind.samples
        var chosen: [Int] = []
        if !pageFirst.isEmpty {
            let matches = terms.isEmpty ? [] : bestMatches(passages, terms: terms, budget: budget)
            chosen = fit(pageFirst + [0] + matches.filter { !pageFirst.contains($0) }, passages, budget: budget)
            kind = .matches
        } else if summary {
            // A summary ("in three short points", "of the pricing part"): mostly
            // a spread across the file, with a third for any words that match.
            let leftover = terms.subtracting(summaryWords)
            if !leftover.isEmpty { chosen = bestMatches(passages, terms: leftover, budget: budget / 3) }
            let used = chosen.map { passages[$0].text.count + 20 }.reduce(0, +)
            // Spread over the whole file within what's left, so the end isn't lost.
            chosen += fit(spread(passages, budget: budget - used).filter { !chosen.contains($0) }, passages, budget: budget - used)
        } else if !terms.isEmpty {
            chosen = bestMatches(passages, terms: terms, budget: budget)
            if !chosen.isEmpty { kind = .matches }
        }
        if chosen.isEmpty { chosen = spread(passages, budget: budget) }
        guard !chosen.isEmpty else { return (String(plain.prefix(budget)), .samples) }

        var out = ""
        var previous = -1
        for i in chosen.sorted() {
            let p = passages[i]
            let follows = previous >= 0 && i == previous + 1
            if previous >= 0 && !follows { out += "[…]\n\n" }
            if let page = p.page, !follows || passages[i - 1].page != page { out += "[Page \(page)]\n" }
            out += p.text + "\n\n"
            previous = i
        }
        return (out.trimmingCharacters(in: .whitespacesAndNewlines), kind)
    }

    // MARK: - Passages

    /// Splits at paragraph breaks into passages of about `passageSize`
    /// characters, remembering the page each starts on (the PDF reader writes
    /// a "[Page N]" line before each page). A long paragraph is cut near
    /// every `passageSize` characters: at a sentence end if one is close, else
    /// at a space, else exactly there. One pass over the text.
    static func split(_ text: String) -> [Passage] {
        var passages: [Passage] = []
        var current = ""
        var currentCount = 0
        var page: Int?
        var currentPage: Int?

        func flush() {
            let t = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { passages.append(Passage(page: currentPage, text: t)) }
            current = ""
            currentCount = 0
        }
        func add(_ piece: String, count: Int) {
            if current.isEmpty { currentPage = page } else { current += "\n\n"; currentCount += 2 }
            current += piece
            currentCount += count
        }

        for var paragraph in text.components(separatedBy: "\n\n") {
            if paragraph.hasPrefix("[Page "), let close = paragraph.firstIndex(of: "]"),
               let n = Int(paragraph[paragraph.index(paragraph.startIndex, offsetBy: 6)..<close]) {
                flush()
                page = n
                paragraph = String(paragraph[paragraph.index(after: close)...].drop { $0.isNewline })
                if paragraph.isEmpty { continue }
            }
            let chars = Array(paragraph)
            if chars.count <= passageSize * 2 {
                add(paragraph, count: chars.count)
            } else {
                var start = 0
                while start < chars.count {
                    let end = cutPoint(chars, from: start)
                    add(String(chars[start..<end]), count: end - start)
                    flush()
                    start = end
                }
            }
            if currentCount >= passageSize { flush() }
        }
        flush()
        return passages
    }

    private static let sentenceEnds: Set<Character> = [".", "!", "?", "\n", "。", "！", "？", "；", ";"]

    /// Where to end a piece of a long paragraph that starts at `start`.
    private static func cutPoint(_ chars: [Character], from start: Int) -> Int {
        let target = start + passageSize
        guard target < chars.count else { return chars.count }
        let low = start + passageSize * 2 / 3, high = min(chars.count, target + 300)
        if let i = (low..<high).first(where: { sentenceEnds.contains(chars[$0]) && $0 >= target - 200 }) { return i + 1 }
        if let i = (low..<high).first(where: { chars[$0] == " " && $0 >= target }) { return i + 1 }
        return target
    }

    // MARK: - Choosing

    private static func spread(_ passages: [Passage], budget: Int) -> [Int] {
        let average = max(1, passages.map(\.text.count).reduce(0, +) / passages.count)
        var count = max(1, min(passages.count, budget / (average + 20)))
        // Evenly from the first passage to the last; fewer samples if longer
        // ones don't fit, rather than losing the end of the file.
        while true {
            let step = count > 1 ? Double(passages.count - 1) / Double(count - 1) : 0
            let chosen = Set((0..<count).map { Int((Double($0) * step).rounded()) }).union([0]).sorted()
            let size = chosen.map { passages[$0].text.count + 20 }.reduce(0, +)
            if size <= budget || count <= 1 { return fit(chosen, passages, budget: budget) }
            count -= 1
        }
    }

    private static func bestMatches(_ passages: [Passage], terms: Set<String>, budget: Int) -> [Int] {
        let words = passages.map { keywordList($0.text) }
        // Words found in fewer passages count more; words in nearly every
        // passage ("customer" in a customer list) count for almost nothing.
        var frequency: [String: Int] = [:]
        for list in words { for w in Set(list) where terms.contains(w) { frequency[w, default: 0] += 1 } }
        let n = Double(passages.count)
        let scores: [Double] = words.map { list in
            var counts: [String: Int] = [:]
            for w in list where terms.contains(w) { counts[w, default: 0] += 1 }
            return counts.reduce(0) { sum, entry in
                let tf = Double(entry.value)
                let df = Double(frequency[entry.key] ?? 1)
                return sum + log((n - df + 0.5) / (df + 0.5) + 1) * tf / (tf + 1.2)
            }
        }
        let matches = passages.indices.filter { $0 != 0 && scores[$0] > 0.05 }.sorted { scores[$0] > scores[$1] }
        if matches.isEmpty { return [] }
        // The best matches first, so a smaller budget drops the weakest; then
        // the start (title, introduction); then what follows the best ones.
        var chosen = fit(Array(matches.prefix(1)) + [0] + matches.dropFirst(), passages, budget: budget)
        let used = chosen.map { passages[$0].text.count + 20 }.reduce(0, +)
        let next = chosen.map { $0 + 1 }.filter { $0 < passages.count && !chosen.contains($0) }
        chosen += fit(next, passages, budget: budget - used)
        return chosen
    }

    /// Takes passages in the given order while they fit (a passage is never
    /// longer than about 1,200 characters, so something always fits).
    private static func fit(_ order: [Int], _ passages: [Passage], budget: Int) -> [Int] {
        var used = 0
        var chosen: [Int] = []
        for i in order where !chosen.contains(i) {
            let size = passages[i].text.count + 20
            guard used + size <= budget else { continue }
            used += size
            chosen.append(i)
        }
        return chosen
    }

    // MARK: - Words

    /// Page numbers the question names: "page 3", "pages 3, 5, and 9",
    /// "pages 10-12", "from page 10 to page 15", "pp. 12–14", "de la página 2
    /// a la 4". At most 10 pages; a range gives its first 10.
    static func requestedPages(_ question: String) -> Set<Int> {
        let q = fold(question)
        let again = #"(?:(?:la|le)\s+)?(?:(?:pages?|paginas?|pp?\.)\s*)?"#
        let range = #"(?:jusqu['’]\s*(?:au|a)|-|–|—|to|through|thru|hasta|au|al|a)"#
        let pattern = try! NSRegularExpression(pattern:
            #"\b(?:pages?|paginas?|pp?\.)\s*(\d{1,4}(?:\s*(?:"# + range + #"|,\s*(?:and|y|et|or)?|and|y|et)\s*"# + again + #"\d{1,4})*)"#)
        var pages = Set<Int>()
        for m in pattern.matches(in: q, range: NSRange(q.startIndex..., in: q)) {
            guard let r = Range(m.range(at: 1), in: q) else { continue }
            // Each item of a list is a page or a range ("1-3 and 7").
            let items = String(q[r]).replacingOccurrences(of: #",|\b(?:and|y|et|or)\b"#, with: ";", options: .regularExpression)
            for item in items.split(separator: ";") {
                let numbers = item.split { !$0.isNumber }.compactMap { Int($0) }
                if numbers.count == 2, numbers[1] > numbers[0], numbers[1] - numbers[0] <= 200 {
                    pages.formUnion(numbers[0]...min(numbers[1], numbers[0] + 9))
                } else {
                    pages.formUnion(numbers)
                }
            }
        }
        return Set(pages.sorted().prefix(10))
    }

    /// Stems of words that ask for a summary.
    static let summaryWords: Set<String> = ["summar", "summary", "overvi", "tldr", "gist", "resume", "resumen",
                                            "resumir", "resumi", "sintes", "synthe", "main", "key", "points", "point"]

    /// A request to summarize: one of those words, as a whole word.
    static func isSummaryRequest(_ question: String) -> Bool {
        let words = Set(rawWords(question))
        if words.contains(where: { $0.hasPrefix("summar") || $0.hasPrefix("summaris") }) { return true }
        if !words.isDisjoint(with: ["tldr", "tl", "gist", "overview", "resume", "resumen", "resumir", "resumeme",
                                    "sintesis", "synthese", "recap"]) { return true }
        let q = fold(question)
        return ["main points", "key points", "what is this", "what's this", "points cles", "puntos clave",
                "idea principal", "idees principales"].contains { q.contains($0) }
    }

    /// The question's useful words, cut to a common stem.
    static func keywords(_ text: String) -> Set<String> { Set(keywordList(text)) }

    private static func keywordList(_ text: String) -> [String] {
        rawWords(text)
            .filter { w in
                guard let first = w.unicodeScalars.first else { return false }
                // Scripts written without spaces (Chinese, Japanese…) have short words.
                if first.value > 0x2E80 { return w.count >= 2 }
                // Two characters only with a digit: "Q3", "5G", "4K", "12".
                return w.count >= 3 || (w.count >= 2 && w.contains(where: \.isNumber))
            }
            .filter { !stopwords.contains($0) }
            .map { $0.count > 6 ? String($0.prefix(6)) : $0 }
    }

    /// Words, as the system splits them (which also splits Chinese and
    /// Japanese), lowercased and without accents.
    private static func rawWords(_ text: String) -> [String] {
        let folded = fold(text)
        var words: [String] = []
        folded.enumerateSubstrings(in: folded.startIndex..., options: [.byWords, .localized]) { word, _, _, _ in
            // "9000,63000" (a CSV row) is one word to the system: split it.
            if let word { words += word.split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        }
        return words
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static let stopwords: Set<String> = [
        // English
        "the", "and", "for", "are", "but", "not", "you", "all", "any", "can", "had", "her", "was", "one", "our",
        "out", "has", "him", "his", "how", "its", "may", "who", "did", "does", "this", "that", "with", "have",
        "from", "they", "will", "would", "there", "their", "what", "about", "which", "when", "where", "why",
        "your", "into", "than", "then", "them", "these", "those", "some", "could", "should", "been", "were",
        "being", "also", "just", "only", "more", "most", "such", "here", "file", "document", "pdf", "page",
        "tell", "explain", "please", "give", "list", "according", "say", "says", "said", "mention", "mentioned",
        // Spanish
        "que", "los", "las", "una", "por", "con", "para", "del", "como", "pero", "sus", "este", "esta", "esto",
        "cual", "cuales", "donde", "cuando", "segun", "dice", "archivo", "documento", "pagina", "sobre",
        // French
        "les", "des", "une", "est", "pour", "dans", "qui", "par", "sur", "pas", "avec", "son", "ses", "quoi",
        "quel", "quelle", "quels", "comment", "fichier", "selon", "dit", "cette", "sont",
    ]
}
