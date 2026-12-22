import Foundation

/// Earlier public versions had a debugging shortcut (Yapper key + D) that saved the focused
/// window's text to ~/Library/Application Support/Yapper/ax-dumps. Nothing else ever used that
/// folder. Release builds no longer have the shortcut, so they delete what it left behind.
enum LeftoverDebugText {
    enum Outcome: Equatable {
        case nothingToDelete
        case deleted
        /// A symlink, or something that isn't a folder: Yapper didn't make it, so it stays.
        case leftAlone
        /// Nothing is remembered, so the next launch tries again.
        case failed
    }

    /// Off the main thread, so launch never waits for it. Development builds still have the
    /// shortcut, so they skip this and keep the folder.
    static func deleteAtLaunch() {
        #if !DEBUG
        Task.detached(priority: .utility) {
            guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
            delete(inApplicationSupport: support)
        }
        #endif
    }

    @discardableResult
    static func delete(inApplicationSupport support: URL) -> Outcome {
        let fm = FileManager.default
        let yapper = support.appendingPathComponent("Yapper", isDirectory: true)
        let folder = yapper.appendingPathComponent("ax-dumps", isDirectory: true)
        do {
            // attributesOfItem describes a symlink itself, not what it points to. The parent is
            // checked too: through a linked one, the delete would land somewhere else.
            for url in [yapper, folder] {
                let type = try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
                guard type == .typeDirectory else {
                    Log.app.info("Leftover debug text: not a plain folder, left alone")
                    return .leftAlone
                }
            }
            // Links inside the folder are removed as links; what they point to is untouched.
            try fm.removeItem(at: folder)
            Log.app.info("Leftover debug text deleted")
            return .deleted
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return .nothingToDelete
        } catch {
            Log.app.error("Couldn't delete leftover debug text: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
    }
}
