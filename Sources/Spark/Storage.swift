import Foundation

/// Reads and writes a Codable value as JSON in ~/Library/Application Support/Spark/.
struct JSONStorage<Value: Codable> {
    let url: URL

    init(url: URL) { self.url = url }

    init(filename: String, folder: String = "Spark") {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent(folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent(filename)
    }

    func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(Value.self, from: data)
        } catch {
            // Keep the unreadable file around rather than silently overwriting it.
            let backup = url.deletingPathExtension().appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: url, to: backup)
            NSLog("Spark: could not decode \(url.lastPathComponent): \(error)")
            return nil
        }
    }

    func save(_ value: Value) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(value).write(to: url, options: .atomic)
        } catch {
            NSLog("Spark: could not save \(url.lastPathComponent): \(error)")
        }
    }
}
