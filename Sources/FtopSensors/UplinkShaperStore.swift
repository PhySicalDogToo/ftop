import Foundation
import FtopCore

public struct UplinkShaperStore: Sendable {
    public static var fileURL: URL {
        Config.fileURL.deletingLastPathComponent().appending(path: "uplink-shaper.json")
    }

    private let url: URL
    public init(url: URL = Self.fileURL) { self.url = url }

    public func load() throws -> UplinkShaperConfiguration {
        let data: Data
        do { data = try Data(contentsOf: url) } catch CocoaError.fileReadNoSuchFile { return .defaults }
        do { return try JSONDecoder().decode(UplinkShaperConfiguration.self, from: data) } catch { throw UplinkShaperStoreError.invalidStoredData }
    }

    public func save(_ configuration: UplinkShaperConfiguration) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(configuration)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
    }
}

public enum UplinkShaperStoreError: LocalizedError, Sendable {
    case invalidStoredData

    public var errorDescription: String? {
        "The saved uplink shaper configuration is invalid. The original file was retained."
    }
}
