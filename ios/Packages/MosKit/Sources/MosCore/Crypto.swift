#if canImport(CryptoKit)
import CommonCrypto
import CryptoKit
import Foundation

public enum VaultError: Error, Equatable { case wrongPassword, damaged, unsupportedVersion(Int), keyMissing }

/// AES-256-GCM for single items. The key lives in the keychain, see SecurityEngine in the app.
public enum VaultCrypto {
    public static func seal(_ d: Data, key: SymmetricKey, context: String) throws -> Data {
        guard let c = try AES.GCM.seal(d, using: key, authenticating: Data(context.utf8)).combined else { throw VaultError.damaged }
        return c
    }
    /// `context` binds the data to its place: swapped files are rejected.
    public static func open(_ d: Data, key: SymmetricKey, context: String) throws -> Data {
        do { return try AES.GCM.open(AES.GCM.SealedBox(combined: d), using: key, authenticating: Data(context.utf8)) } catch { throw VaultError.damaged }
    }
}

/// Backup file: "MOSB", version, rounds, salt, then AES-GCM with a key from the password (PBKDF2-SHA256).
public enum BackupFile {
    static let magic = Data("MOSB".utf8)
    public static let version: UInt8 = 1
    public static let rounds: UInt32 = 600_000

    static func key(_ password: String, salt: Data, rounds: UInt32) throws -> SymmetricKey {
        var out = [UInt8](repeating: 0, count: 32)
        let pw = Array(password.precomposedStringWithCanonicalMapping.utf8).map { CChar(bitPattern: $0) }, s = [UInt8](salt)
        let r = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pw, pw.count, s, s.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &out, out.count)
        guard r == kCCSuccess else { throw VaultError.damaged }
        return SymmetricKey(data: out)
    }

    public static func seal(_ d: Data, password: String, rounds: UInt32 = BackupFile.rounds) throws -> Data {
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        var head = magic + [version]
        withUnsafeBytes(of: rounds.littleEndian) { head.append(contentsOf: $0) }
        head += salt
        guard let body = try AES.GCM.seal(d, using: key(password, salt: salt, rounds: rounds), authenticating: head).combined else { throw VaultError.damaged }
        return head + body
    }

    public static func open(_ file: Data, password: String) throws -> Data {
        let b = [UInt8](file)
        guard b.count > 25 + 28, Data(b[0..<4]) == magic else { throw VaultError.damaged }
        guard b[4] == version else { throw VaultError.unsupportedVersion(Int(b[4])) }
        let rounds = UInt32(b[5]) | UInt32(b[6]) << 8 | UInt32(b[7]) << 16 | UInt32(b[8]) << 24
        guard (1_000...10_000_000).contains(rounds) else { throw VaultError.damaged }
        let k = try key(password, salt: Data(b[9..<25]), rounds: rounds)
        do { return try AES.GCM.open(AES.GCM.SealedBox(combined: Data(b[25...])), using: k, authenticating: Data(b[0..<25])) } catch { throw VaultError.wrongPassword }
    }
}
#endif
