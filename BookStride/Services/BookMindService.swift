//
//  BookMindService.swift
//  BookStride
//
//  Spoiler-free on-device memory companion ("Book Mind") bounded strictly to pages
//  the user has already read (1...currentReadCeiling). Extracts embedded PDF text or
//  runs offline Apple Vision OCR (Bengali bn-BD + English en-US) via PDFium on scanned pages.
//

import Foundation
import CoreGraphics
import NaturalLanguage
import PDFKit

// MARK: - Domain Models

public enum BookMindEntityKind: String, Codable, Sendable {
    case person
    case place
    case term

    public var displayName: String {
        switch self {
        case .person: return "Character"
        case .place: return "Place"
        case .term: return "Key Term"
        }
    }

    public var iconName: String {
        switch self {
        case .person: return "person.fill"
        case .place: return "mappin.and.ellipse"
        case .term: return "sparkle.magnifyingglass"
        }
    }
}

public struct BookMindMention: Identifiable, Hashable, Sendable {
    public let id: String
    public let page: Int
    public let snippet: String

    public init(page: Int, snippet: String) {
        self.id = "\(page)_\(snippet.hashValue)"
        self.page = page
        self.snippet = snippet
    }
}

public struct BookMindEntity: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let kind: BookMindEntityKind
    public let firstAppearancePage: Int
    public let appearancePages: [Int]
    public let mentionCount: Int
    public let firstAppearanceSnippet: String
    public let latestSnippet: String
    public let mentions: [BookMindMention]

    public init(
        id: String,
        displayName: String,
        kind: BookMindEntityKind,
        firstAppearancePage: Int,
        appearancePages: [Int],
        mentionCount: Int,
        firstAppearanceSnippet: String,
        latestSnippet: String,
        mentions: [BookMindMention]
    ) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.firstAppearancePage = firstAppearancePage
        self.appearancePages = appearancePages
        self.mentionCount = mentionCount
        self.firstAppearanceSnippet = firstAppearanceSnippet
        self.latestSnippet = latestSnippet
        self.mentions = mentions
    }
}

public enum BookMindUserTraceKind: String, Sendable {
    case bookmark
    case marginNote
    case markup
    case quote

    public var label: String {
        switch self {
        case .bookmark: return "Bookmark"
        case .marginNote: return "Margin Note"
        case .markup: return "Highlight / Sketch"
        case .quote: return "Saved Quote"
        }
    }

    public var iconName: String {
        switch self {
        case .bookmark: return "bookmark.fill"
        case .marginNote: return "note.text"
        case .markup: return "highlighter"
        case .quote: return "quote.opening"
        }
    }
}

public struct BookMindUserTrace: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: BookMindUserTraceKind
    public let pageNumber: Int
    public let preview: String

    public init(kind: BookMindUserTraceKind, pageNumber: Int, preview: String) {
        self.id = "\(kind.rawValue)_\(pageNumber)_\(preview.hashValue)"
        self.kind = kind
        self.pageNumber = pageNumber
        self.preview = preview
    }
}

public struct BookMindRecapBullet: Identifiable, Hashable, Sendable {
    public let id: String
    public let page: Int
    public let text: String

    public init(page: Int, text: String) {
        self.id = "\(page)_\(text.hashValue)"
        self.page = page
        self.text = text
    }
}

public struct BookMindRecap: Sendable {
    public let ceilingPage: Int
    public let windowStartPage: Int
    public let lastReadLabel: String
    public let indexedWindowPageCount: Int
    public let totalWindowPageCount: Int
    public let bullets: [BookMindRecapBullet]
    public let userTraces: [BookMindUserTrace]

    public init(
        ceilingPage: Int,
        windowStartPage: Int,
        lastReadLabel: String,
        indexedWindowPageCount: Int,
        totalWindowPageCount: Int,
        bullets: [BookMindRecapBullet],
        userTraces: [BookMindUserTrace]
    ) {
        self.ceilingPage = ceilingPage
        self.windowStartPage = windowStartPage
        self.lastReadLabel = lastReadLabel
        self.indexedWindowPageCount = indexedWindowPageCount
        self.totalWindowPageCount = totalWindowPageCount
        self.bullets = bullets
        self.userTraces = userTraces
    }
}

// MARK: - Spoiler Policy & Formatting

public enum BookMindPolicy {
    public static let returnWhisperGapDays = 2
    public static let recentRecapWindowSpan = 20

    /// Returns the number of days since `lastReadDate` if a returning reader whisper pill should be shown.
    public static func returningGapDays(
        lastReadDate: Date?,
        currentPage: Int,
        now: Date = Date()
    ) -> Int? {
        guard currentPage >= 3, let lastReadDate else { return nil }
        let seconds = now.timeIntervalSince(lastReadDate)
        guard seconds > 0 else { return nil }
        let days = Int(seconds / 86_400)
        return days >= returnWhisperGapDays ? days : nil
    }

    /// Formats "Left off at Page X • Y days ago" cleanly for the Where Was I? header.
    public static func formatLastReadLabel(
        page: Int,
        lastReadDate: Date?,
        now: Date = Date()
    ) -> String {
        guard let lastReadDate else {
            return "Left off at Page \(max(1, page))"
        }
        let elapsedSeconds = max(0, now.timeIntervalSince(lastReadDate))
        let days = Int(elapsedSeconds / 86_400)
        let recency: String
        if days == 0 {
            recency = "Read today"
        } else if days == 1 {
            recency = "Yesterday"
        } else {
            recency = "\(days) days ago"
        }
        return "Left off at Page \(max(1, page)) • \(recency)"
    }

    /// Strict spoiler boundary filter: discards every page <= 0 or > `ceilingPage`.
    public static func spoilerBoundedPages(
        from pages: [Int: String],
        ceilingPage: Int
    ) -> [Int: String] {
        guard ceilingPage >= 1 else { return [:] }
        var bounded: [Int: String] = [:]
        for (page, text) in pages where page >= 1 && page <= ceilingPage {
            bounded[page] = text
        }
        return bounded
    }
}

// MARK: - Local Cache Store (Zero-Copy, Outside Source PDF)

public struct BookMindBookCache: Codable, Sendable {
    public var bookId: UUID
    public var highestIndexedPage: Int
    public var pages: [Int: String]
    public var updatedAt: Date

    public init(
        bookId: UUID,
        highestIndexedPage: Int = 0,
        pages: [Int: String] = [:],
        updatedAt: Date = Date()
    ) {
        self.bookId = bookId
        self.highestIndexedPage = highestIndexedPage
        self.pages = pages
        self.updatedAt = updatedAt
    }
}

public final class BookMindCacheStore: Sendable {
    public static let shared = BookMindCacheStore()

    private let customBaseDirectory: URL?

    public init(baseDirectory: URL? = nil) {
        self.customBaseDirectory = baseDirectory
    }

    private func cacheDirectory() -> URL? {
        if let customBaseDirectory {
            try? FileManager.default.createDirectory(at: customBaseDirectory, withIntermediateDirectories: true)
            return customBaseDirectory
        }
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = appSupport
            .appendingPathComponent("BookStride", isDirectory: true)
            .appendingPathComponent("BookMindCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func cacheFileURL(for bookId: UUID) -> URL? {
        cacheDirectory()?.appendingPathComponent("\(bookId.uuidString).json")
    }

    public func loadCache(for bookId: UUID) -> BookMindBookCache {
        guard let url = cacheFileURL(for: bookId),
              let data = try? Data(contentsOf: url) else {
            return BookMindBookCache(bookId: bookId)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(BookMindBookCache.self, from: data) {
            return decoded
        }
        return BookMindBookCache(bookId: bookId)
    }

    public func saveCache(_ cache: BookMindBookCache) {
        guard let url = cacheFileURL(for: cache.bookId) else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(cache) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

// MARK: - Multilingual Spoiler-Free Analyzer (English + Bengali)

public enum BookMindAnalyzer {
    private static let englishStopwords: Set<String> = [
        "the", "and", "but", "for", "nor", "yet", "so", "with", "that", "this", "these", "those",
        "from", "into", "onto", "upon", "about", "above", "below", "under", "after", "before",
        "while", "when", "where", "which", "who", "whom", "whose", "what", "why", "how",
        "there", "their", "they", "them", "she", "her", "hers", "him", "his", "you", "your",
        "our", "ours", "one", "two", "three", "four", "five", "page", "chapter", "part",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "january", "february", "march", "april", "may", "june", "july", "august",
        "september", "october", "november", "december", "mr", "mrs", "ms", "dr", "sir",
        "well", "then", "now", "here", "just", "only", "very", "even", "still", "more",
        "however", "meanwhile", "suddenly", "perhaps", "never", "always", "although", "though",
        "because", "since", "until", "would", "could", "should", "have", "been", "were", "said"
    ]

    private static let bengaliStopwords: Set<String> = [
        "এবং", "কিন্তু", "তবে", "তাই", "যদি", "যেন", "যে", "যা", "যখন", "তখন", "কোথায়",
        "এখন", "আগে", "পরে", "থেকে", "দিয়ে", "নিয়ে", "করে", "করা", "হয়ে", "হচ্ছে", "হলো",
        "হল", "বলেন", "বলল", "বললাম", "বললেন", "বলে", "আমি", "তুমি", "আপনি", "তিনি", "তারা",
        "আমার", "তোমার", "তাঁর", "তার", "আমাদের", "তোমাদের", "একটা", "একটি", "কিছু", "অনেক",
        "সব", "আর", "এই", "সেই", "ওই", "কোন", "কোনো", "কি", "কী", "না", "নয়", "হয়", "আছে",
        "ছিল", "ছিলেন", "থাকবে", "পারে", "পারি", "খুব", "খুবই", "একটু", "শুধু", "মাত্র",
        "মধ্যে", "উপর", "নিচে", "কাছে", "পাশে", "সঙ্গে", "সাথে", "জন্য", "কারণ", "কেন", "কিভাবে"
    ]

    private static let bengaliHonorificSuffixes: Set<String> = [
        "খালা", "মামা", "চাচা", "কাকা", "মাসি", "পিসি", "দাদা", "দিদি", "ভাই", "ভাইজান",
        "আপা", "ভাবী", "বৌদি", "সাহেব", "বাবু", "স্যার", "ডাক্তার", "মাস্টার", "ঠাকুর", "দেবী"
    ]

    /// Splits English + Bengali prose into clean readable sentences (`।`, `॥`, `.`, `!`, `?`).
    public static func splitSentences(in text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard !normalized.isEmpty else { return [] }

        var sentences: [String] = []
        var buffer = ""
        let chars = Array(normalized)

        for i in chars.indices {
            let ch = chars[i]
            buffer.append(ch)

            let isSentenceMark = (ch == "।" || ch == "॥" || ch == "." || ch == "!" || ch == "?")
            let isParagraphBreak = (ch == "\n" && i + 1 < chars.count && chars[i + 1] == "\n")

            if isSentenceMark {
                // Avoid splitting inside decimal numbers or abbreviations like "p. 17" / "Mr."
                if ch == "." {
                    let prevChar = i > 0 ? chars[i - 1] : " "
                    let nextChar = i + 1 < chars.count ? chars[i + 1] : " "
                    if prevChar.isNumber && nextChar.isNumber {
                        continue
                    }
                    let trimmedWord = buffer.split(whereSeparator: { $0.isWhitespace }).last.map(String.init) ?? ""
                    if trimmedWord.count <= 3 {
                        continue
                    }
                }
                let nextChar = i + 1 < chars.count ? chars[i + 1] : " "
                if nextChar == "\"" || nextChar == "”" || nextChar == "'" || nextChar == "’" || nextChar == ")" {
                    continue
                }
                let finalized = collapseWhitespace(buffer)
                if !finalized.isEmpty {
                    sentences.append(finalized)
                }
                buffer = ""
            } else if ch == "\"" || ch == "”" || ch == "’" || ch == "'" {
                let prevChar = i > 0 ? chars[i - 1] : " "
                if prevChar == "." || prevChar == "!" || prevChar == "?" || prevChar == "।" {
                    let finalized = collapseWhitespace(buffer)
                    if !finalized.isEmpty {
                        sentences.append(finalized)
                    }
                    buffer = ""
                }
            } else if isParagraphBreak {
                let finalized = collapseWhitespace(buffer)
                if !finalized.isEmpty {
                    sentences.append(finalized)
                }
                buffer = ""
            }
        }

        let tail = collapseWhitespace(buffer)
        if !tail.isEmpty {
            sentences.append(tail)
        }
        return sentences
    }

    /// Generates a strictly spoiler-bounded "Catch Me Up" recap covering pages `max(1, ceilingPage - 19)...ceilingPage`.
    public static func buildRecap(
        allPages: [Int: String],
        ceilingPage: Int,
        lastReadDate: Date?,
        now: Date = Date(),
        bookmarkedPages: [Int] = [],
        pageNotes: [Int: String] = [:],
        highlightedPages: Set<Int> = [],
        journalQuotes: [(page: Int?, text: String)] = []
    ) -> BookMindRecap {
        let safeCeiling = max(1, ceilingPage)
        let boundedAll = BookMindPolicy.spoilerBoundedPages(from: allPages, ceilingPage: safeCeiling)
        let windowStart = max(1, safeCeiling - BookMindPolicy.recentRecapWindowSpan + 1)
        let totalWindow = max(1, safeCeiling - windowStart + 1)

        var windowPages: [(page: Int, text: String)] = []
        for p in windowStart...safeCeiling {
            if let text = boundedAll[p], !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                windowPages.append((p, text))
            }
        }

        let entities = extractEntities(from: boundedAll, ceilingPage: safeCeiling, limit: 16)
        let entityNames = entities.map { $0.displayName.lowercased() }

        var candidates: [RecapCandidate] = []
        var globalIdx = 0

        for entry in windowPages {
            let sentences = splitSentences(in: entry.text)
            for (localIdx, rawSentence) in sentences.enumerated() {
                let s = collapseWhitespace(rawSentence)
                guard s.count >= 24 && s.count <= 240 else { continue }
                guard !looksLikeBoilerplate(s) else { continue }

                var score = 1.0
                if localIdx == 0 {
                    score += 0.45
                }
                if s.contains("“") || s.contains("\"") || s.contains("?") || s.contains("!") {
                    score += 0.55
                }
                let lower = s.lowercased()
                let entityHits = entityNames.filter { lower.contains($0) }.count
                score += Double(min(3, entityHits)) * 0.9

                let tokens = significantTokens(in: s)
                let uniqueTokens = Set(tokens)
                if !tokens.isEmpty {
                    let lexicalRichness = Double(uniqueTokens.count) / Double(tokens.count)
                    score += lexicalRichness * 0.8
                }
                // Favor medium-length expressive sentences over tiny fragments
                if s.count >= 45 && s.count <= 165 {
                    score += 0.65
                }

                candidates.append(RecapCandidate(page: entry.page, orderIndex: globalIdx, text: s, score: score))
                globalIdx += 1
            }
        }

        // Select up to 4 well-spread salient bullets across the recent reading window, preserving story order.
        let picked = selectChronologicalRecapBullets(from: candidates, maxCount: 4)
        let traces = buildUserTraces(
            ceilingPage: safeCeiling,
            windowStart: windowStart,
            bookmarkedPages: bookmarkedPages,
            pageNotes: pageNotes,
            highlightedPages: highlightedPages,
            journalQuotes: journalQuotes
        )

        return BookMindRecap(
            ceilingPage: safeCeiling,
            windowStartPage: windowStart,
            lastReadLabel: BookMindPolicy.formatLastReadLabel(page: safeCeiling, lastReadDate: lastReadDate, now: now),
            indexedWindowPageCount: windowPages.count,
            totalWindowPageCount: totalWindow,
            bullets: picked,
            userTraces: traces
        )
    }

    /// Extracts prominent characters, places, and key recurring concepts strictly within pages `1...ceilingPage`.
    public static func extractEntities(
        from allPages: [Int: String],
        ceilingPage: Int,
        limit: Int = 24
    ) -> [BookMindEntity] {
        let safeCeiling = max(1, ceilingPage)
        let bounded = BookMindPolicy.spoilerBoundedPages(from: allPages, ceilingPage: safeCeiling)
        let sortedPages = bounded.keys.sorted()

        struct MutableAccumulator {
            var displayName: String
            var kind: BookMindEntityKind
            var mentionPages: Set<Int> = []
            var totalCount: Int = 0
            var mentions: [BookMindMention] = []
        }

        var accumulators: [String: MutableAccumulator] = [:]

        func record(rawName: String, kind: BookMindEntityKind, page: Int, pageText: String, weight: Int = 1) {
            let cleanedName = cleanEntitySurface(rawName)
            guard cleanedName.count >= 2 else { return }
            let lowerKey = cleanedName.lowercased()
            guard !englishStopwords.contains(lowerKey),
                  !bengaliStopwords.contains(lowerKey),
                  Int(cleanedName) == nil else {
                return
            }

            if accumulators[lowerKey] == nil {
                accumulators[lowerKey] = MutableAccumulator(displayName: cleanedName, kind: kind)
            } else if accumulators[lowerKey]!.kind == .term && kind != .term {
                accumulators[lowerKey]!.kind = kind
            }

            accumulators[lowerKey]!.mentionPages.insert(page)
            accumulators[lowerKey]!.totalCount += weight
            if accumulators[lowerKey]!.mentions.count < 8,
               !accumulators[lowerKey]!.mentions.contains(where: { $0.page == page }),
               let snippet = extractSnippet(for: cleanedName, in: pageText) {
                accumulators[lowerKey]!.mentions.append(BookMindMention(page: page, snippet: snippet))
            }
        }

        for page in sortedPages {
            guard let text = bounded[page], !text.isEmpty else { continue }

            // 1. Apple NaturalLanguage named-entity detection (strong for English names/places)
            let tagger = NLTagger(tagSchemes: [.nameType])
            tagger.string = text
            let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
            tagger.enumerateTags(
                in: text.startIndex..<text.endIndex,
                unit: .word,
                scheme: .nameType,
                options: options
            ) { tag, range in
                guard let tag else { return true }
                let token = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                let kind: BookMindEntityKind?
                switch tag {
                case .personalName: kind = .person
                case .placeName: kind = .place
                case .organizationName: kind = .term
                default: kind = nil
                }
                if let kind {
                    record(rawName: token, kind: kind, page: page, pageText: text)
                }
                return true
            }

            // 2. Bengali kinship/honorific proper phrases (e.g. "মাজেদা খালা", "রহিম সাহেব")
            let rawTokens = tokenizePreservingScript(in: text)
            if rawTokens.count >= 2 {
                for idx in 1..<rawTokens.count {
                    let current = rawTokens[idx]
                    let prev = rawTokens[idx - 1]
                    if bengaliHonorificSuffixes.contains(current),
                       isBengaliWord(prev),
                       prev.count >= 2,
                       !bengaliStopwords.contains(prev) {
                        record(rawName: "\(prev) \(current)", kind: .person, page: page, pageText: text, weight: 2)
                    }
                }
            }

            // 3. Repeated non-sentence-initial capitalized English names & frequent Bengali nouns
            var prevEndedSentence = true
            for token in rawTokens {
                let clean = cleanEntitySurface(token)
                let endsSentence = token.hasSuffix(".") || token.hasSuffix("!") || token.hasSuffix("?") || token.hasSuffix("।")

                if isBengaliWord(clean) {
                    if clean.count >= 3,
                       !bengaliStopwords.contains(clean),
                       !bengaliHonorificSuffixes.contains(clean) {
                        record(rawName: clean, kind: .term, page: page, pageText: text)
                    }
                } else if !prevEndedSentence,
                          let first = clean.first, first.isUppercase, first.isLetter,
                          clean.count >= 3,
                          !englishStopwords.contains(clean.lowercased()) {
                    record(rawName: clean, kind: .term, page: page, pageText: text)
                }
                prevEndedSentence = endsSentence
            }
        }

        // Remove single-word subsets if a richer multi-word phrase containing them has strong support
        // e.g., keep "Majeda Khala" / "মাজেদা খালা" rather than duplicate "Majeda" / "মাজেদা" when identical.
        let candidates = accumulators.values.filter { acc in
            // Keep named persons/places appearing cleanly, or general terms appearing >= 2 times (or >= 2 pages)
            if acc.kind == .person || acc.kind == .place {
                return acc.totalCount >= 1
            }
            return acc.mentionPages.count >= 2 || acc.totalCount >= 3
        }

        let sorted = candidates.sorted { lhs, rhs in
            if lhs.kind != rhs.kind {
                if lhs.kind == .person { return true }
                if rhs.kind == .person { return false }
            }
            if lhs.mentionPages.count != rhs.mentionPages.count {
                return lhs.mentionPages.count > rhs.mentionPages.count
            }
            if lhs.totalCount != rhs.totalCount {
                return lhs.totalCount > rhs.totalCount
            }
            return (lhs.mentionPages.min() ?? 1) < (rhs.mentionPages.min() ?? 1)
        }

        var results: [BookMindEntity] = []
        for item in sorted.prefix(limit) {
            let pages = item.mentionPages.sorted()
            guard let firstPage = pages.first else { continue }
            let orderedMentions = item.mentions.sorted { $0.page < $1.page }
            let firstSnippet = orderedMentions.first?.snippet ?? ""
            let latestSnippet = orderedMentions.last?.snippet ?? firstSnippet

            results.append(
                BookMindEntity(
                    id: item.displayName.lowercased(),
                    displayName: item.displayName,
                    kind: item.kind,
                    firstAppearancePage: firstPage,
                    appearancePages: pages,
                    mentionCount: item.totalCount,
                    firstAppearanceSnippet: firstSnippet,
                    latestSnippet: latestSnippet,
                    mentions: orderedMentions
                )
            )
        }
        return results
    }

    /// Searches any custom name or term across strictly `1...ceilingPage` and builds an on-the-fly entity dossier.
    public static func lookupTerm(
        _ rawQuery: String,
        in allPages: [Int: String],
        ceilingPage: Int
    ) -> BookMindEntity? {
        let query = collapseWhitespace(rawQuery)
        guard query.count >= 2 else { return nil }
        let safeCeiling = max(1, ceilingPage)
        let bounded = BookMindPolicy.spoilerBoundedPages(from: allPages, ceilingPage: safeCeiling)

        var pages: [Int] = []
        var mentions: [BookMindMention] = []
        var totalHits = 0

        for page in bounded.keys.sorted() {
            guard let text = bounded[page],
                  text.localizedCaseInsensitiveContains(query) else {
                continue
            }
            pages.append(page)
            totalHits += countOccurrences(of: query, in: text)
            if mentions.count < 12, let snippet = extractSnippet(for: query, in: text) {
                mentions.append(BookMindMention(page: page, snippet: snippet))
            }
        }

        guard let firstPage = pages.first else { return nil }
        return BookMindEntity(
            id: "lookup_\(query.lowercased())",
            displayName: query,
            kind: .term,
            firstAppearancePage: firstPage,
            appearancePages: pages,
            mentionCount: totalHits,
            firstAppearanceSnippet: mentions.first?.snippet ?? "",
            latestSnippet: mentions.last?.snippet ?? mentions.first?.snippet ?? "",
            mentions: mentions
        )
    }

    // MARK: - Private Text Helpers

    private struct RecapCandidate {
        let page: Int
        let orderIndex: Int
        let text: String
        let score: Double
    }

    private static func selectChronologicalRecapBullets(
        from candidates: [RecapCandidate],
        maxCount: Int
    ) -> [BookMindRecapBullet] {
        // Deduplicate near-identical sentences while preserving top scoring picks across timeline buckets.
        guard !candidates.isEmpty else { return [] }
        let sortedByScore = candidates.sorted { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.01 {
                return lhs.score > rhs.score
            }
            return lhs.orderIndex < rhs.orderIndex
        }

        var selected: [RecapCandidate] = []
        for cand in sortedByScore {
            let duplicate = selected.contains { existing in
                existing.text.prefix(24).lowercased() == cand.text.prefix(24).lowercased()
            }
            if duplicate { continue }
            // Spread out so not all bullets come from the exact same page unless few pages exist
            let samePageCount = selected.filter { $0.page == cand.page }.count
            if samePageCount >= 2 && candidates.count > maxCount * 2 {
                continue
            }
            selected.append(cand)
            if selected.count >= maxCount {
                break
            }
        }

        return selected
            .sorted { ($0.page, $0.orderIndex) < ($1.page, $1.orderIndex) }
            .map { BookMindRecapBullet(page: $0.page, text: $0.text) }
    }

    private static func buildUserTraces(
        ceilingPage: Int,
        windowStart: Int,
        bookmarkedPages: [Int],
        pageNotes: [Int: String],
        highlightedPages: Set<Int>,
        journalQuotes: [(page: Int?, text: String)]
    ) -> [BookMindUserTrace] {
        var traces: [BookMindUserTrace] = []

        for page in Set(bookmarkedPages).sorted().reversed() where page >= 1 && page <= ceilingPage {
            if let note = pageNotes[page] {
                traces.append(BookMindUserTrace(kind: .marginNote, pageNumber: page, preview: note))
            } else {
                traces.append(BookMindUserTrace(kind: .bookmark, pageNumber: page, preview: "Bookmarked Page \(page)"))
            }
        }

        for (page, note) in pageNotes where page >= 1 && page <= ceilingPage && !bookmarkedPages.contains(page) {
            traces.append(BookMindUserTrace(kind: .marginNote, pageNumber: page, preview: note))
        }

        for page in highlightedPages.sorted().reversed() where page >= 1 && page <= ceilingPage {
            traces.append(BookMindUserTrace(kind: .markup, pageNumber: page, preview: "Saved highlight / sketch on Page \(page)"))
        }

        for q in journalQuotes {
            let p = q.page ?? 0
            guard p >= 1, p <= ceilingPage else { continue }
            let preview = collapseWhitespace(q.text)
            if !preview.isEmpty {
                traces.append(BookMindUserTrace(kind: .quote, pageNumber: p, preview: preview))
            }
        }

        // Prioritize traces inside the recent window, then closest pages behind `ceilingPage`.
        let prioritized = traces.sorted { lhs, rhs in
            let lhsInWindow = lhs.pageNumber >= windowStart
            let rhsInWindow = rhs.pageNumber >= windowStart
            if lhsInWindow != rhsInWindow {
                return lhsInWindow
            }
            return lhs.pageNumber > rhs.pageNumber
        }

        var unique: [BookMindUserTrace] = []
        var seenPageKind: Set<String> = []
        for item in prioritized {
            let key = "\(item.kind.rawValue)_\(item.pageNumber)"
            if seenPageKind.insert(key).inserted {
                unique.append(item)
            }
            if unique.count >= 8 { break }
        }
        return unique
    }

    private static func looksLikeBoilerplate(_ sentence: String) -> Bool {
        let lower = sentence.lowercased()
        if lower.hasPrefix("isbn") || lower.hasPrefix("copyright") || lower.hasPrefix("all rights reserved") {
            return true
        }
        if lower.hasPrefix("chapter ") && sentence.count < 32 {
            return true
        }
        let letterCount = sentence.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        return letterCount < 14
    }

    private static func significantTokens(in text: String) -> [String] {
        text.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { token in
                token.count >= 3 &&
                !englishStopwords.contains(token.lowercased()) &&
                !bengaliStopwords.contains(token)
            }
    }

    private static func tokenizePreservingScript(in text: String) -> [String] {
        text.split { $0.isWhitespace || $0.isNewline }.map(String.init)
    }

    private static func cleanEntitySurface(_ raw: String) -> String {
        let trimSet = CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines).union(.symbols)
        return raw.trimmingCharacters(in: trimSet)
    }

    private static func isBengaliWord(_ string: String) -> Bool {
        guard !string.isEmpty else { return false }
        return string.unicodeScalars.contains { $0.value >= 0x0980 && $0.value <= 0x09FF }
    }

    private static func countOccurrences(of query: String, in text: String) -> Int {
        var count = 0
        var searchRange = text.startIndex..<text.endIndex
        while let found = text.range(of: query, options: .caseInsensitive, range: searchRange) {
            count += 1
            searchRange = found.upperBound..<text.endIndex
        }
        return count
    }

    private static func extractSnippet(for term: String, in text: String) -> String? {
        let sentences = splitSentences(in: text)
        if let matching = sentences.first(where: { $0.localizedCaseInsensitiveContains(term) }) {
            let trimmed = collapseWhitespace(matching)
            if trimmed.count <= 180 {
                return trimmed
            }
            return String(trimmed.prefix(177)) + "…"
        }
        guard let range = text.range(of: term, options: .caseInsensitive) else { return nil }
        let start = text.index(range.lowerBound, offsetBy: -50, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: 90, limitedBy: text.endIndex) ?? text.endIndex
        let raw = collapseWhitespace(String(text[start..<end]))
        return raw.isEmpty ? nil : raw
    }

    private static func collapseWhitespace(_ raw: String) -> String {
        raw.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Live Reader Controller (Incremental Spoiler-Fenced OCR + Cache)

@MainActor
public final class BookMindController: ObservableObject {
    @Published public private(set) var spoilerCeilingPage: Int = 1
    @Published public private(set) var indexedPageCount: Int = 0
    @Published public private(set) var isIndexing: Bool = false
    @Published public private(set) var recap: BookMindRecap?
    @Published public private(set) var entities: [BookMindEntity] = []
    @Published public private(set) var searchQuery: String = ""
    @Published public private(set) var customLookupResult: BookMindEntity?

    private let bookId: UUID
    private let cacheStore: BookMindCacheStore
    private var cache: BookMindBookCache
    private var documentURL: URL?
    private var format: BookSourceFormat = .manual
    private var totalPages: Int = 1
    private var lastReadDate: Date?
    private var bookmarkedPages: [Int] = []
    private var pageNotes: [Int: String] = [:]
    private var highlightedPages: Set<Int> = []
    private var journalQuotes: [(page: Int?, text: String)] = []
    private var epubPageTexts: [Int: String] = [:]
    private var scanImageProvider: (@Sendable (_ pageNumber: Int) async -> CGImage?)?
    private var indexingTask: Task<Void, Never>?
    private var settleDebounceTask: Task<Void, Never>?
    private var recomputeTask: Task<Void, Never>?

    public init(bookId: UUID, cacheStore: BookMindCacheStore = .shared) {
        self.bookId = bookId
        self.cacheStore = cacheStore
        self.cache = cacheStore.loadCache(for: bookId)
    }

    deinit {
        settleDebounceTask?.cancel()
        recomputeTask?.cancel()
        indexingTask?.cancel()
    }

    public func configure(
        documentURL: URL?,
        format: BookSourceFormat,
        totalPages: Int,
        initialPage: Int,
        lastReadDate: Date?,
        bookmarkedPages: [Int],
        pageNotes: [Int: String],
        highlightedPages: Set<Int>,
        journalQuotes: [(page: Int?, text: String)],
        epubPageTexts: [Int: String] = [:],
        scanImageProvider: (@Sendable (_ pageNumber: Int) async -> CGImage?)? = nil
    ) {
        self.documentURL = documentURL
        self.format = format
        self.totalPages = max(1, totalPages)
        self.lastReadDate = lastReadDate
        self.bookmarkedPages = bookmarkedPages
        self.pageNotes = pageNotes
        self.highlightedPages = highlightedPages
        self.journalQuotes = journalQuotes
        self.epubPageTexts = epubPageTexts
        self.scanImageProvider = scanImageProvider

        // Merge EPUB page texts directly into cache when reading EPUBs
        if format == .epub && !epubPageTexts.isEmpty {
            for (page, text) in epubPageTexts where !text.isEmpty {
                cache.pages[page] = text
            }
        }

        advanceSpoilerCeiling(to: initialPage, immediate: true)
    }

    public func updateUserMetadata(
        bookmarkedPages: [Int],
        pageNotes: [Int: String],
        highlightedPages: Set<Int>,
        journalQuotes: [(page: Int?, text: String)]
    ) {
        self.bookmarkedPages = bookmarkedPages
        self.pageNotes = pageNotes
        self.highlightedPages = highlightedPages
        self.journalQuotes = journalQuotes
        recomputeDerivedViews()
    }

    public func advanceSpoilerCeiling(to currentPage: Int, immediate: Bool = false) {
        let clamped = min(max(1, currentPage), max(1, totalPages))
        let ceilingChanged = clamped > spoilerCeilingPage || spoilerCeilingPage < 1
        if ceilingChanged {
            spoilerCeilingPage = max(spoilerCeilingPage, clamped)
        }

        settleDebounceTask?.cancel()
        if immediate {
            recomputeDerivedViews()
            scheduleIncrementalIndexing()
        } else {
            // Defer heavy analysis & background OCR until scrolling settles so live page movement stays 60/120fps.
            settleDebounceTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1400))
                guard !Task.isCancelled, let self else { return }
                self.recomputeDerivedViews()
                self.scheduleIncrementalIndexing()
            }
        }
    }

    public func runSearch(query: String) {
        searchQuery = query
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            customLookupResult = nil
            return
        }
        customLookupResult = BookMindAnalyzer.lookupTerm(
            trimmed,
            in: cache.pages,
            ceilingPage: spoilerCeilingPage
        )
    }

    public func recomputeDerivedViews() {
        let ceiling = spoilerCeilingPage
        let bounded = BookMindPolicy.spoilerBoundedPages(from: cache.pages, ceilingPage: ceiling)
        indexedPageCount = bounded.count

        let lastRead = lastReadDate
        let bookmarks = bookmarkedPages
        let notes = pageNotes
        let highlights = highlightedPages
        let quotes = journalQuotes
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        recomputeTask?.cancel()
        recomputeTask = Task { [weak self] in
            let computed = await Task.detached(priority: .utility) {
                let nextRecap = BookMindAnalyzer.buildRecap(
                    allPages: bounded,
                    ceilingPage: ceiling,
                    lastReadDate: lastRead,
                    bookmarkedPages: bookmarks,
                    pageNotes: notes,
                    highlightedPages: highlights,
                    journalQuotes: quotes
                )
                let nextEntities = BookMindAnalyzer.extractEntities(
                    from: bounded,
                    ceilingPage: ceiling,
                    limit: 24
                )
                let nextLookup: BookMindEntity? = query.count >= 2
                    ? BookMindAnalyzer.lookupTerm(query, in: bounded, ceilingPage: ceiling)
                    : nil
                return (nextRecap, nextEntities, nextLookup)
            }.value

            guard !Task.isCancelled, let self else { return }
            self.recap = computed.0
            self.entities = computed.1
            if query.count >= 2 {
                self.customLookupResult = computed.2
            }
        }
    }

    private func scheduleIncrementalIndexing() {
        guard format == .pdf, let documentURL else { return }

        let targetCeiling = spoilerCeilingPage
        var missingPages: [Int] = []

        // 1. Prioritize recent recap window (most recent first so Where Was I? populates immediately)
        let recentStart = max(1, targetCeiling - BookMindPolicy.recentRecapWindowSpan + 1)
        for p in stride(from: targetCeiling, through: recentStart, by: -1) {
            if cache.pages[p] == nil {
                missingPages.append(p)
            }
        }
        // 2. Prioritize early chapter introductions (Pages 1...20)
        if targetCeiling > 1 {
            for p in 1...min(targetCeiling, 20) where cache.pages[p] == nil && !missingPages.contains(p) {
                missingPages.append(p)
            }
        }
        // 3. Fill remaining gap pages strictly behind ceiling
        for p in 1...targetCeiling where cache.pages[p] == nil && !missingPages.contains(p) {
            missingPages.append(p)
        }

        guard !missingPages.isEmpty else {
            isIndexing = false
            return
        }

        indexingTask?.cancel()
        isIndexing = true
        let imageRenderer = scanImageProvider

        indexingTask = Task { [weak self] in
            guard let self else { return }
            let pdfDoc = await Task.detached(priority: .utility) {
                PDFDocument(url: documentURL)
            }.value

            var newlyCachedCount = 0
            for pageNumber in missingPages {
                guard !Task.isCancelled else { break }

                var resolvedText: String? = nil
                if let doc = pdfDoc,
                   let pdfPage = doc.page(at: pageNumber - 1),
                   let rawString = pdfPage.string {
                    let letterCount = rawString.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
                    if letterCount >= 20 {
                        resolvedText = QuoteTextProcessor.cleanExtractedLines(
                            rawString.components(separatedBy: .newlines)
                        ).cleanedText
                    }
                }

                // Scanned JP2 / image-only fallback via offline Vision OCR (Bengali bn-BD + English en-US)
                if resolvedText == nil, let renderer = imageRenderer,
                   let cgImage = await renderer(pageNumber) {
                    if let ocrResult = try? await QuoteScannerService.shared.recognizeText(
                        from: cgImage,
                        recognitionLanguages: ["bn-BD", "en-US"]
                    ) {
                        resolvedText = ocrResult.fullText
                    }
                }

                guard !Task.isCancelled else { break }
                self.cache.pages[pageNumber] = resolvedText ?? ""
                self.cache.highestIndexedPage = max(self.cache.highestIndexedPage, pageNumber)
                self.cache.updatedAt = Date()
                newlyCachedCount += 1

                if newlyCachedCount % 4 == 0 || pageNumber == missingPages.last {
                    let snapshot = self.cache
                    let store = self.cacheStore
                    Task.detached(priority: .background) {
                        store.saveCache(snapshot)
                    }
                    self.recomputeDerivedViews()
                }
                try? await Task.sleep(for: .milliseconds(90))
            }

            if !Task.isCancelled {
                let snapshot = self.cache
                let store = self.cacheStore
                Task.detached(priority: .background) {
                    store.saveCache(snapshot)
                }
                self.isIndexing = false
                self.recomputeDerivedViews()
            }
        }
    }
}
