import Foundation

// This runs away from the main actor. URLSession's lines buffer incomplete
// UTF-8 across network packets. A legacy server may return multi-line JSON.
enum HomeStream {
    enum Failure: LocalizedError {
        case incomplete
        var errorDescription: String? { "The connection closed before Home finished loading." }
    }

    static func read<Lines: AsyncSequence>(_ lines: Lines, streaming: Bool,
                                           preview: @MainActor (WatchHome) -> Void) async throws -> WatchHome
        where Lines.Element == String {
        let decoder = JSONDecoder()
        var document = Data()
        for try await line in lines {
            try Task.checkCancellation()
            if !streaming {
                document.append(contentsOf: line.utf8)
                document.append(10)
                continue
            }
            if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let frame = try decoder.decode(WatchHome.self, from: Data(line.utf8))
            if frame.partial != true { return frame }
            await preview(frame)
        }
        try Task.checkCancellation()
        if !streaming, !document.isEmpty {
            let home = try decoder.decode(WatchHome.self, from: document)
            if home.partial != true { return home }
        }
        throw Failure.incomplete
    }

    // Playback may also return 409. Only a missing profile needs the picker.
    static func needsProfile(status: Int, message: String?) -> Bool {
        status == 409 && message == "Choose who's watching first."
    }
}
