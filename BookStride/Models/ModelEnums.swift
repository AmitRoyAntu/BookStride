//
//  ModelEnums.swift
//  BookStride
//
//  Shared domain enumerations for reading status, session status, and journal types.
//

import Foundation

public enum ReadingStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case currentlyReading = "Currently Reading"
    case wantToRead = "Want to Read"
    case finished = "Finished"
    case abandoned = "Abandoned"
    
    public var id: String { rawValue }
    
    public var iconName: String {
        switch self {
        case .currentlyReading: return "book.circle.fill"
        case .wantToRead: return "bookmark.circle"
        case .finished: return "checkmark.circle.fill"
        case .abandoned: return "pause.circle"
        }
    }
}

public enum SessionStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case active = "Active"
    case paused = "Paused"
    case completed = "Completed"
    case cancelled = "Cancelled"
    
    public var id: String { rawValue }
}

public enum JournalEntryType: String, Codable, CaseIterable, Identifiable, Sendable {
    case note = "Note"
    case quote = "Quote"
    case reflection = "Reflection"
    case keyTakeaway = "Key Takeaway"
    
    public var id: String { rawValue }
    
    public var iconName: String {
        switch self {
        case .note: return "note.text"
        case .quote: return "quote.opening"
        case .reflection: return "sparkles"
        case .keyTakeaway: return "lightbulb"
        }
    }
}

public enum BookSourceFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case manual = "Manual"
    case epub = "EPUB"
    case pdf = "PDF"
    
    public var id: String { rawValue }
    public var displayName: String { rawValue }
    
    public var iconName: String {
        switch self {
        case .manual: return "book.closed"
        case .epub: return "doc.richtext"
        case .pdf: return "doc.text.fill"
        }
    }
}

/// Tap-only preset shelf tags requiring zero keyboard input.
public enum BookTag: String, Codable, CaseIterable, Identifiable, Sendable {
    case bengali = "Bengali"
    case fiction = "Fiction"
    case nonFiction = "Non-Fiction"
    case study = "Study"
    case nightRead = "Night Read"
    case classic = "Classic"
    case philosophy = "Philosophy"
    case shortStory = "Short Story"
    
    public var id: String { rawValue }
    
    public var iconName: String {
        switch self {
        case .bengali: return "character.book.closed"
        case .fiction: return "sparkles"
        case .nonFiction: return "globe"
        case .study: return "graduationcap"
        case .nightRead: return "moon.stars"
        case .classic: return "building.columns"
        case .philosophy: return "brain.head.profile"
        case .shortStory: return "text.book.closed"
        }
    }
    
    public static func decodeList(from raw: String?) -> [BookTag] {
        guard let raw, !raw.isEmpty else { return [] }
        return raw
            .split(separator: ",")
            .compactMap { BookTag(rawValue: String($0).trimmingCharacters(in: .whitespaces)) }
    }
    
    public static func encodeList(_ tags: [BookTag]) -> String? {
        var unique: [BookTag] = []
        for tag in tags where !unique.contains(tag) {
            unique.append(tag)
        }
        return unique.isEmpty ? nil : unique.map(\.rawValue).joined(separator: ",")
    }
}

