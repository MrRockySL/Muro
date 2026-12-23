import Foundation
import os

/// Runs the small helper that tells Muro what a browser on this Mac is
/// playing (`NowPlaying/MuroNowPlaying.m`, where how and why are told).
///
/// Since macOS 15.4 only Apple's own programs are told what plays, so the
/// helper is a library loaded by macOS's own `/usr/bin/perl`, in a process of
/// its own. It asks for no permission. It runs only between `start` and
/// `stop`, does nothing between two changes, and ends by itself when Muro
/// does, however Muro ends.
@MainActor
public final class NowPlayingHelper {
    /// Loads the library named and calls the one function in it.
    private static let loader = """
    require DynaLoader; \
    my $library = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error(); \
    my $start = DynaLoader::dl_find_symbol($library, "muro_now_playing") or die "no symbol"; \
    my $run = DynaLoader::dl_install_xsub("main::muro_now_playing", $start); \
    &$run();
    """
    private static let perl = "/usr/bin/perl"
    private static let log = Logger(subsystem: "com.mrrockysl.muro", category: "songs")

    /// Where it is in Muro.app.
    public static var bundled: URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Frameworks/MuroNowPlaying.dylib")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private let library: URL
    private let onLine: @MainActor (NowPlayingLine) -> Void
    private let onEnd: @MainActor () -> Void
    private var process: Process?
    private var input: FileHandle?
    /// Each start has a number, so what a stopped one still says is ignored.
    private var run = 0
    private var startedAt = Date.distantPast
    private var quickEnds = 0
    private var restart: Task<Void, Never>?

    /// `onEnd` is called when it can say no more: the helper ended by itself,
    /// or this macOS has nothing for it.
    public init(
        library: URL, onLine: @escaping @MainActor (NowPlayingLine) -> Void, onEnd: @escaping @MainActor () -> Void
    ) {
        self.library = library
        self.onLine = onLine
        self.onEnd = onEnd
    }

    public var isRunning: Bool { process?.isRunning == true }
    /// Which process it is, for tests.
    public var processIdentifier: Int32? { process?.processIdentifier }

    public func start() {
        guard process == nil, restart == nil else { return }
        quickEnds = 0
        launch()
    }

    public func stop() {
        run += 1
        restart?.cancel()
        restart = nil
        // The helper ends when its input closes. Told as well, for one that
        // never got as far as reading it.
        try? input?.close()
        input = nil
        process?.terminate()
        process = nil
    }

    /// "picture", or a button with the app it is for ("pause com.apple.Safari").
    public func send(_ words: String) {
        guard let input, process?.isRunning == true else { return }
        try? input.write(contentsOf: Data((words + "\n").utf8))
    }

    private func launch() {
        // A library still marked as downloaded makes macOS put a warning on
        // screen. Muro takes the mark off itself when it opens
        // (LockScreenService.clearQuarantine); until then this waits.
        guard getxattr(library.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) < 0 else {
            Self.log.error("the now playing helper is still marked as downloaded")
            again()
            return
        }
        run += 1
        let mine = run
        let made = Process()
        made.executableURL = URL(fileURLWithPath: Self.perl)
        made.arguments = ["-e", Self.loader, library.path]
        // Nothing of Muro's own surroundings can change how perl starts.
        made.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()]
        made.currentDirectoryURL = URL(fileURLWithPath: "/")
        let toHelper = Pipe(), fromHelper = Pipe()
        made.standardInput = toHelper
        made.standardOutput = fromHelper
        made.standardError = FileHandle.nullDevice
        // Writing to a helper that has just ended is an error to look at,
        // never a signal that ends Muro.
        _ = fcntl(toHelper.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        let lines = Lines()
        fromHelper.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let read = lines.add(data).compactMap(NowPlayingLine.init(json:))
            guard !read.isEmpty else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.run == mine else { return }
                    for line in read { self.heard(line) }
                }
            }
        }
        made.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.run == mine else { return }
                    self.ended()
                }
            }
        }
        do {
            try made.run()
        } catch {
            Self.log.error("the now playing helper did not start: \(error.localizedDescription, privacy: .public)")
            fromHelper.fileHandleForReading.readabilityHandler = nil
            again()
            return
        }
        process = made
        input = toHelper.fileHandleForWriting
        startedAt = Date()
    }

    private func heard(_ line: NowPlayingLine) {
        if line == .unavailable {
            Self.log.error("this macOS does not say what is playing")
            stop()
            onEnd()
            return
        }
        onLine(line)
    }

    /// It ended by itself: something in macOS changed under it, or somebody
    /// quit it in Activity Monitor.
    private func ended() {
        process = nil
        input = nil
        onEnd()
        if Date().timeIntervalSince(startedAt) > 60 { quickEnds = 0 }
        Self.log.error("the now playing helper ended")
        again()
    }

    /// Starts it again after a wait, longer each time, and not at all after
    /// the fifth end in a row.
    private func again() {
        quickEnds += 1
        guard quickEnds <= 5 else { return }
        let seconds = [2.0, 5, 20, 60, 120][quickEnds - 1]
        restart = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            self.restart = nil
            self.launch()
        }
    }

    /// Puts together the lines of what arrives in pieces. Used by one
    /// reader at a time.
    private final class Lines: @unchecked Sendable {
        private var rest = Data()

        func add(_ data: Data) -> [Data] {
            rest.append(data)
            var lines: [Data] = []
            while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
                lines.append(Data(rest[rest.startIndex ..< end]))
                rest = Data(rest[rest.index(after: end)...])
            }
            return lines
        }
    }
}
