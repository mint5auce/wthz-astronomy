import Foundation
import Observation

struct Favourite: Identifiable {
    struct ID: Hashable {
        let chat: UUID
        let turn: UUID
    }

    let id: ID
    let title: String
    let turn: Exchange
    let date: Date
}

/// Keep the activity log independent of transcripts. Write just the changed conversation.
@MainActor @Observable
final class ConversationArchive {
    static var local: URL {
        URL.applicationSupportDirectory.appending(path: "WTHz Spectra/Ask Spectra", directoryHint: .isDirectory)
    }

    let directory: URL
    private(set) var saved: [Conversation] = []
    private(set) var recent: [Activity] = []
    var error: String?
    private let files = FileManager.default
    private var activityURL: URL { directory.appending(path: "activity.json") }

    init(directory: URL) {
        self.directory = directory
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            for url in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                do {
                    if url.lastPathComponent == activityURL.lastPathComponent {
                        recent = try JSONDecoder().decode([Activity].self, from: Data(contentsOf: url))
                    } else if url.pathExtension == "chat" {
                        let chat = try JSONDecoder().decode(Conversation.self, from: Data(contentsOf: url))
                        if url.lastPathComponent == filename(chat.id) { saved.append(chat) }
                    }
                } catch { self.error = "Some local history could not be read." }
            }
        } catch { self.error = "Could not open local conversation storage." }
    }

    private func filename(_ id: UUID) -> String { id.uuidString + ".chat" }

    private func write(_ value: some Encodable, to url: URL) throws {
        let data = try JSONEncoder().encode(value)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif
    }

    // Derive favourites from saved chats so deletion and retention apply immediately.
    func favourites(matching query: String) -> [Favourite] {
        var matches: [Favourite] = []
        for chat in saved {
            let matchesTitle = query.isEmpty || chat.title.localizedCaseInsensitiveContains(query)
            for turn in chat.exchanges {
                guard let date = turn.favouritedAt,
                      matchesTitle || turn.label.localizedCaseInsensitiveContains(query)
                      || turn.transcript.localizedCaseInsensitiveContains(query) else { continue }
                let title = chat.title.hasSuffix(turn.titleSuffix) ? turn.label : chat.title
                matches.append(Favourite(id: .init(chat: chat.id, turn: turn.id), title: title,
                                         turn: turn, date: date))
            }
        }
        return matches.sorted { $0.date > $1.date }
    }

    @discardableResult
    func save(_ chat: Conversation) -> Bool {
        do {
            try write(chat, to: directory.appending(path: filename(chat.id)))
            saved.removeAll { $0.id == chat.id }
            saved.insert(chat, at: 0)
            return true
        } catch {
            self.error = "Couldn’t save this conversation. It remains open in memory."
            return false
        }
    }

    func delete(_ id: UUID) {
        do {
            try files.removeItem(at: directory.appending(path: filename(id)))
            saved.removeAll { $0.id == id }
        } catch { self.error = "Couldn’t delete a saved conversation." }
    }

    func clear() {
        do {
            for url in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                where url.pathExtension == "chat" && UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil {
                try files.removeItem(at: url)
                saved.removeAll { filename($0.id) == url.lastPathComponent }
            }
        } catch { self.error = "Couldn’t delete all conversations." }
    }

    func clearActivity() {
        do {
            if files.fileExists(atPath: activityURL.path) { try files.removeItem(at: activityURL) }
            recent = []
        } catch { self.error = "Couldn’t clear recent activity." }
    }

    func record(_ topic: AskTopic, days: Int, now: Date = .now) {
        guard days > 0, topic != .general else { return }
        recent.insert(Activity(topic: topic, date: now), at: 0)
        trim(days: days, now: now)
        persistActivity()
    }

    private func trim(days: Int, now: Date) {
        let cutoff = now.addingTimeInterval(-86400 * Double(min(30, days)))
        recent = Array(recent.filter { $0.date > cutoff }.prefix(100))
    }

    private func persistActivity() {
        do { try write(recent, to: activityURL) }
        catch { self.error = "Couldn’t save recent activity." }
    }

    func prune(activityDays: Int, historyDays: Int, now: Date = .now) {
        if activityDays == 0 { clearActivity() }
        else {
            let previous = recent
            trim(days: activityDays, now: now)
            if recent != previous { persistActivity() }
        }
        if historyDays > 0 {
            let cutoff = now.addingTimeInterval(-86400 * Double(historyDays))
            for chat in saved where chat.updated < cutoff { delete(chat.id) }
        }
    }
}
