import Foundation
import SwiftData

/// In 1.1.0 and 1.2.0 Google Photos and Google Drive could be linked. What that left behind goes at the first start without
/// it. Photos that were saved from there into folders of Library are like any other, and stay.
extension LibraryStore {
    /// The key to the account, the settings, and what was read from it.
    static func forgetGoogleAccount() {
        try? KeychainEntry(name: "google").write(nil)
        for key in ["googleClientID", "onlineSpan", "googlePhotosChoice"] { UserDefaults.standard.removeObject(forKey: key) }
        try? FileManager.default.removeItem(at: URL.cachesDirectory.appendingPathComponent("Online", isDirectory: true))
    }

    /// The folders, which only showed what is in the account.
    func removeGoogleFolders() {
        let all = (try? context.fetch(FetchDescriptor<Folder>())) ?? []
        for folder in all where folder.sourceRaw.hasPrefix("google.") { delete(folder) }
    }
}
