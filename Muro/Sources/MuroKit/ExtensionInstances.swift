import Foundation

/// The wallpaper extension's processes on this Mac, whichever account they
/// belong to.
///
/// Every account that shows a Muro lock screen runs the extension for itself,
/// from the one Muro in Applications. Muro used to ask "is it running" without
/// asking for whom, so with two accounts logged in, one whose extension was
/// gone saw the other's and left its own lock screen black (a Discord report,
/// November 2026).
public struct ExtensionInstance: Equatable, Sendable {
    public let uid: uid_t
    public let pid: pid_t
    public let executable: String

    public init(uid: uid_t, pid: pid_t, executable: String) {
        self.uid = uid
        self.pid = pid
        self.executable = executable
    }

    /// Where the extension's program sits inside its bundle.
    public static let programPath = "/MuroWallpaperExtension.appex/Contents/MacOS/MuroWallpaperExtension"

    /// The arguments for `/bin/ps` that `parse` reads. The program's path and
    /// not its arguments, so a command that only names the extension is never
    /// taken for it.
    public static let psArguments = ["-axwwo", "uid=,pid=,comm="]

    public static func parse(_ output: String) -> [ExtensionInstance] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let uid = uid_t(parts[0]), let pid = pid_t(parts[1]) else { return nil }
            let executable = parts[2].trimmingCharacters(in: .whitespaces)
            guard executable.hasSuffix(programPath) else { return nil }
            return ExtensionInstance(uid: uid, pid: pid, executable: executable)
        }
    }
}
