import CoreServices
import Foundation

/// What Match the Song asks of a music app through AppleScript: what it is
/// playing when Match the Song starts, and the menu bar's back, play or
/// pause, and next.
///
/// macOS asks the person once, the first time, whether Muro may control the
/// app ("Muro wants access to control Spotify"). The notifications the apps
/// post need no such thing, so everything else works without it.
///
/// Every script checks the app is running first and does nothing if it is
/// not, so a press of a button never opens Spotify or Music by itself. Run by
/// `osascript` in a process of its own, never on the main thread: an app
/// that is slow to answer, or the question macOS puts on screen, keeps the
/// script waiting, and only the script.
public enum SongScripts {
    public enum Control: Sendable {
        case playPause, next, previous
    }

    public enum Failure: Error, Equatable, Sendable {
        /// The person said no, now or before (System Settings > Privacy &
        /// Security > Automation).
        case notAllowed
        /// The app did not answer in time.
        case timedOut
        /// Anything else, with AppleScript's number for it.
        case failed(Int)
    }

    /// Prints the state, then the song's id, name, artist, album, from
    /// Spotify its cover link (an empty line from Apple Music), how far into
    /// the song it is and its length, one to a line
    /// (`PlayerReports.fromScript`). Prints nothing when the app is not
    /// running.
    public static func stateScript(_ player: MusicPlayer) -> String {
        switch player {
        case .spotify:
            return """
            if application id "com.spotify.client" is running then
                tell application id "com.spotify.client"
                    set s to (player state as string)
                    try
                        set t to current track
                        return s & linefeed & (id of t) & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (album of t) & linefeed & (artwork url of t) & linefeed & (player position as string) & linefeed & (((duration of t) / 1000) as string)
                    on error
                        return s
                    end try
                end tell
            end if
            return ""
            """
        case .appleMusic:
            return """
            if application id "com.apple.Music" is running then
                tell application id "com.apple.Music"
                    set s to (player state as string)
                    if s is "stopped" then return s
                    try
                        set t to current track
                        return s & linefeed & (persistent ID of t) & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (album of t) & linefeed & "" & linefeed & (player position as string) & linefeed & ((duration of t) as string)
                    on error
                        return s
                    end try
                end tell
            end if
            return ""
            """
        case .browser:
            return "return \"\""
        }
    }

    public static func controlScript(_ player: MusicPlayer, _ control: Control) -> String {
        guard let app = player.bundleID else { return "return \"\"" }
        let command: String
        switch (player, control) {
        case (_, .playPause): command = "playpause"
        case (_, .next): command = "next track"
        // Apple Music's own back button: to the start of the song, or to the
        // song before when it has only just begun.
        case (.appleMusic, .previous): command = "back track"
        case (_, .previous): command = "previous track"
        }
        return """
        if application id "\(app)" is running then
            tell application id "\(app)" to \(command)
        end if
        return ""
        """
    }

    /// Writes the cover Apple Music holds for the song playing into the file
    /// named by the script's one argument. For a song of the person's own,
    /// which no store knows.
    public static let appleMusicArtworkScript = """
    on run argv
        if application id "com.apple.Music" is running then
            tell application id "com.apple.Music"
                set d to raw data of artwork 1 of current track
            end tell
            set f to open for access (POSIX file (item 1 of argv)) with write permission
            try
                set eof f to 0
                write d to f
                close access f
            on error
                close access f
                return ""
            end try
            return "ok"
        end if
        return ""
    end run
    """

    /// Runs a script, off the main thread, and gives back what it printed.
    public static func run(
        _ script: String, arguments: [String] = [], timeout: TimeInterval = 30
    ) async -> Result<String, Failure> {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                done.resume(returning: runNow(script, arguments: arguments, timeout: timeout))
            }
        }
    }

    /// What a script printed, read on threads of their own so a full pipe
    /// can never hold the script up.
    private final class Printed: @unchecked Sendable {
        var output = Data()
        var errors = Data()
    }

    private static func runNow(_ script: String, arguments: [String], timeout: TimeInterval) -> Result<String, Failure> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script] + arguments
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        let printed = Printed()
        let reading = DispatchGroup()
        reading.enter()
        DispatchQueue.global(qos: .utility).async {
            printed.output = output.fileHandleForReading.readDataToEndOfFile()
            reading.leave()
        }
        reading.enter()
        DispatchQueue.global(qos: .utility).async {
            printed.errors = errors.fileHandleForReading.readDataToEndOfFile()
            reading.leave()
        }
        do {
            try process.run()
        } catch {
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
            return .failure(.failed(-1))
        }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = reading.wait(timeout: .now() + 2)
            return .failure(.timedOut)
        }
        _ = reading.wait(timeout: .now() + 2)
        guard process.terminationStatus == 0 else {
            let number = errorNumber(in: String(decoding: printed.errors, as: UTF8.self))
            return .failure(number == -1743 ? .notAllowed : .failed(number))
        }
        var text = String(decoding: printed.output, as: UTF8.self)
        if text.hasSuffix("\n") { text.removeLast() }
        return .success(text)
    }

    /// The number in "execution error: Not authorized to send Apple events to
    /// Spotify. (-1743)".
    static func errorNumber(in text: String) -> Int {
        guard let open = text.range(of: "(", options: .backwards),
              let close = text.range(of: ")", options: .backwards, range: open.upperBound..<text.endIndex),
              let number = Int(text[open.upperBound..<close.lowerBound])
        else { return 0 }
        return number
    }

    /// Whether Muro may already control the app, without ever asking: true
    /// once the person has said yes. Asking is left to the first button
    /// press, or the moment Match the Song is turned on.
    public static func isAllowed(_ player: MusicPlayer) -> Bool {
        guard let app = player.bundleID else { return false }
        let target = NSAppleEventDescriptor(bundleIdentifier: app)
        guard let address = target.aeDesc else { return false }
        let status = AEDeterminePermissionToAutomateTarget(
            address, AEEventClass(typeWildCard), AEEventID(typeWildCard), false
        )
        return status == noErr
    }
}

/// How far into the song the app is, asked with one Apple Event from inside
/// Muro, not a script run in a process of its own: it costs about a
/// millisecond, so the words can be kept in time with a seek. Apple Music's
/// notifications never say how far into the song it is; Spotify's do, but
/// not on every seek. Asked only where the person already allowed Muro to
/// control the app (`SongScripts.isAllowed`), so macOS never asks because of
/// it, and never on the main thread: an app that is busy can take its time
/// to answer.
public enum SongPosition {
    /// The app's `player position` (code `pPos` in both apps), in seconds,
    /// or nil if it did not answer within a second.
    public static func ask(_ player: MusicPlayer) async -> Double? {
        await withCheckedContinuation { (done: CheckedContinuation<Double?, Never>) in
            DispatchQueue.global(qos: .utility).async {
                done.resume(returning: askNow(player))
            }
        }
    }

    static func askNow(_ player: MusicPlayer) -> Double? {
        guard let app = player.bundleID else { return nil }
        let target = NSAppleEventDescriptor(bundleIdentifier: app)
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kAECoreSuite), eventID: AEEventID(kAEGetData),
            targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        // "player position of application": a property of the app itself.
        let specifier = NSAppleEventDescriptor.record()
        specifier.setDescriptor(NSAppleEventDescriptor(typeCode: DescType(typeProperty)), forKeyword: AEKeyword(keyAEDesiredClass))
        specifier.setDescriptor(NSAppleEventDescriptor(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        specifier.setDescriptor(NSAppleEventDescriptor(typeCode: code("pPos")), forKeyword: AEKeyword(keyAEKeyData))
        specifier.setDescriptor(NSAppleEventDescriptor.null(), forKeyword: AEKeyword(keyAEContainer))
        guard let object = specifier.coerce(toDescriptorType: DescType(typeObjectSpecifier)) else { return nil }
        event.setParam(object, forKeyword: AEKeyword(keyDirectObject))
        guard let reply = try? event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 1),
              let value = reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
        else { return nil }
        if let number = value.coerce(toDescriptorType: DescType(typeIEEE64BitFloatingPoint)) {
            return number.doubleValue
        }
        return Double(value.stringValue?.replacingOccurrences(of: ",", with: ".") ?? "")
    }

    private static func code(_ text: String) -> OSType {
        text.utf8.reduce(0) { ($0 << 8) | OSType($1) }
    }
}
