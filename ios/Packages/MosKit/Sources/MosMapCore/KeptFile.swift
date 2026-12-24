import Foundation

/// A finished file that was expensive to make, kept with what it was made from. It can be handed on again as long as
/// nothing that went into it has changed, for example after saving to Photos failed. Releasing it deletes the file.
public final class KeptFile<Key: Equatable> {
    public let url: URL
    private let key: Key

    public init(_ url: URL, made key: Key) { self.url = url; self.key = key }

    /// False also if the file is gone, for example because the system cleared the temporary folder.
    public func holds(_ key: Key) -> Bool { key == self.key && FileManager.default.fileExists(atPath: url.path) }

    deinit { try? FileManager.default.removeItem(at: url) }
}
