import CommonCrypto
import Foundation

/// A passcode as Library keeps it: only what tells whether one that was typed is the same.
struct Passcode: Codable, Equatable {
    let length: Int
    private let salt: Data
    private let hash: Data
    private let rounds: Int

    init?(_ code: String, rounds: Int = 120_000) {
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        guard let hash = Self.hash(of: code, salt, rounds) else { return nil }
        length = code.count
        self.salt = salt
        self.hash = hash
        self.rounds = rounds
    }

    func matches(_ code: String) -> Bool {
        guard let typed = Self.hash(of: code, salt, rounds) else { return false }
        return typed == hash
    }

    /// PBKDF2 with SHA-256.
    private static func hash(of code: String, _ salt: Data, _ rounds: Int) -> Data? {
        var hash = [UInt8](repeating: 0, count: 32)
        let salt = [UInt8](salt)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), code, code.utf8.count, salt, salt.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &hash, hash.count)
        return status == kCCSuccess ? Data(hash) : nil
    }
}
