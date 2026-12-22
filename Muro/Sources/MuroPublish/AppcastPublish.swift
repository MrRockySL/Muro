import Foundation
import CryptoKit
import MuroKit

// muro-publish appcast <Muro-X.dmg> [--upload] [--test]
//
// Tells every Muro from 6.4 on that a new version is out (Updater.swift in
// the app). It reads the DMG's own Muro.app for the version, signs the DMG
// with the private key on this Mac, checks that signature against the public
// key inside that same Muro, and writes appcast.xml: one item, the newest
// release.
//
//   appcast.xml               on Muro's server, beside the catalog. Every
//                             Muro looks here about once an hour.
//   updates-test/appcast.xml  with --test, plus the DMG itself beside it.
//                             Only a Mac told to read it does:
//                             defaults write com.mrrockysl.muro updateFeedURL \
//                               https://cdn.murowallpaper.com/updates-test/appcast.xml
//
// Without --test the DMG is the one on the GitHub release (v<version>), and
// the upload stops unless that file is already there and the same size: a
// list pointing at a missing download would fail on every Mac at once.
//
// The private key never leaves ~/.config/muro/sparkle-private-key and is
// never printed. Sparkle's sign_update reads it straight from the file.
//
// The DEFAULT is a dry run: nothing leaves this Mac without --upload.

private let appcastUsage = """
    usage: muro-publish appcast <Muro-X.dmg> [--upload] [--test]
                                [--sign-update PATH] [--key-file PATH] [--out PATH]

      --upload       put the list (and with --test the DMG) on the server
                     (default: dry run, only writes the list here)
      --test         the hidden test list, updates-test/appcast.xml, with the DMG
                     beside it, instead of the real one and GitHub
      --sign-update  Sparkle's sign_update (found in .build/artifacts by default)
      --key-file     the private key (default ~/.config/muro/sparkle-private-key)
      --out          where to write the list here (default ./appcast.xml)
    """

func publishAppcast(_ arguments: [String]) -> Never {
    var upload = false
    var test = false
    var dmgPath: String?
    var signUpdatePath: String?
    var keyFile = NSString(string: "~/.config/muro/sparkle-private-key").expandingTildeInPath
    var outPath = "appcast.xml"
    var args = arguments
    func value(_ flag: String) -> String {
        guard !args.isEmpty else { die("\(flag) needs a value") }
        return args.removeFirst()
    }
    while !args.isEmpty {
        let argument = args.removeFirst()
        switch argument {
        case "--upload": upload = true
        case "--dry-run": upload = false
        case "--test": test = true
        case "--sign-update": signUpdatePath = value(argument)
        case "--key-file": keyFile = NSString(string: value(argument)).expandingTildeInPath
        case "--out": outPath = value(argument)
        case "--help", "-h":
            print(appcastUsage)
            exit(0)
        default:
            if argument.hasPrefix("--") { die("unknown option \(argument)") }
            guard dmgPath == nil else { die("one DMG only") }
            dmgPath = argument
        }
    }
    guard let dmgPath else { die(appcastUsage) }
    let dmg = URL(fileURLWithPath: NSString(string: dmgPath).expandingTildeInPath).standardizedFileURL
    guard dmg.pathExtension.lowercased() == "dmg", FileManager.default.fileExists(atPath: dmg.path) else {
        die("no DMG at \(dmg.path)")
    }
    guard FileManager.default.fileExists(atPath: keyFile) else { die("no private key at \(keyFile)") }
    let signUpdate = findSignUpdate(signUpdatePath)
    guard let config = R2Config.load() else { die("no R2 config at \(R2Config.configPath)") }
    let base = config.publicBaseURL.hasSuffix("/") ? String(config.publicBaseURL.dropLast()) : config.publicBaseURL

    // MARK: What is inside the DMG

    let app = readMuroInside(dmg)
    print("DMG:        \(dmg.lastPathComponent)")
    print("Muro:       \(app.version) (\(app.build)), macOS \(app.minimumSystem) or later")

    // MARK: Sign, then check the signature the way Sparkle will

    let (status, output) = appcastCapture(signUpdate, ["--ed-key-file", keyFile, dmg.path])
    guard status == 0 else { die("sign_update failed (exit \(status)): \(output.trimmingCharacters(in: .whitespacesAndNewlines))") }
    guard let signature = firstMatch(#"sparkle:edSignature="([^"]+)""#, in: output),
          let lengthText = firstMatch(#"length="([0-9]+)""#, in: output),
          let length = Int64(lengthText)
    else { die("sign_update gave no signature: \(output)") }
    let size = (try? FileManager.default.attributesOfItem(atPath: dmg.path)[.size] as? NSNumber)?.int64Value ?? -1
    guard length == size else { die("sign_update measured \(length) bytes, the DMG is \(size)") }
    guard let keyData = Data(base64Encoded: app.publicKey),
          let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
          let signatureData = Data(base64Encoded: signature),
          let dmgData = try? Data(contentsOf: dmg, options: .mappedIfSafe),
          publicKey.isValidSignature(signatureData, for: dmgData)
    else { die("the signature does not match the public key inside this Muro. Nothing published.") }
    print("Signature:  checked against this Muro's public key, it matches")

    // MARK: Where it goes

    let dmgName = dmg.lastPathComponent
    let feedKey = test ? "updates-test/appcast.xml" : "appcast.xml"
    let download: URL
    let page: URL
    if test {
        download = URL(string: "\(base)/updates-test/\(dmgName)")!
        page = URL(string: "https://github.com/MrRockySL/Muro/releases")!
    } else {
        download = URL(string: "https://github.com/MrRockySL/Muro/releases/download/v\(app.version)/\(dmgName)")!
        page = URL(string: "https://github.com/MrRockySL/Muro/releases/tag/v\(app.version)")!
        if app.feed != "\(base)/\(feedKey)" {
            print("warning:    this Muro reads \(app.feed), not \(base)/\(feedKey)")
        }
    }
    let release = Appcast.Release(
        version: app.version, build: app.build, minimumSystemVersion: app.minimumSystem,
        downloadURL: download, length: length, edSignature: signature,
        releaseNotesURL: page, published: Date()
    )
    let xml = Appcast.xml(for: release)
    let out = URL(fileURLWithPath: outPath)
    do { try xml.write(to: out, atomically: true, encoding: .utf8) } catch {
        die("could not write \(out.path): \(error.localizedDescription)")
    }
    print("List:       \(out.path)")
    print("Download:   \(download.absoluteString)")
    print("Goes to:    \(base)/\(feedKey)")

    guard upload else {
        print("\nDry run: nothing uploaded. Add --upload to publish.")
        exit(0)
    }

    // MARK: Upload

    do {
        if test {
            print("uploading the DMG to updates-test/ …")
            try r2Put(file: dmg, key: "updates-test/\(dmgName)", contentType: "application/x-apple-diskimage",
                      cacheControl: "public, max-age=60", config: config)
        } else {
            // The list goes up only after the download it names is there.
            let (code, served) = headLength(download)
            guard code == 200 else {
                die("\(download.absoluteString) answers HTTP \(code). Publish the GitHub release with this DMG first. Nothing published.")
            }
            if let served, served != length {
                die("the DMG on GitHub is \(served) bytes, this one is \(length). Nothing published.")
            }
        }
        try r2Put(file: out, key: feedKey, contentType: "application/xml",
                  cacheControl: "public, max-age=60", config: config)
    } catch {
        die("\(error)")
    }
    // What every Muro will read now.
    if let live = URL(string: "\(base)/\(feedKey)"),
       let data = try? Data(contentsOf: live),
       String(decoding: data, as: UTF8.self) == xml {
        print("\nLive: \(live.absoluteString) now offers Muro \(app.version) (\(app.build)).")
    } else {
        print("\nUploaded. The server may take up to a minute to show the new list.")
    }
    exit(0)
}

// MARK: - The Muro inside a DMG

private struct MuroInDMG {
    var version: String
    var build: String
    var minimumSystem: String
    var publicKey: String
    var feed: String
}

/// Mounts the DMG read-only, out of sight, reads its Muro.app and checks its
/// signature, then puts the DMG away again.
private func readMuroInside(_ dmg: URL) -> MuroInDMG {
    let (status, output) = appcastCapture("/usr/bin/hdiutil",
                                          ["attach", "-nobrowse", "-readonly", "-noautoopen", "-plist", dmg.path])
    guard status == 0,
          let plist = try? PropertyListSerialization.propertyList(from: Data(output.utf8), format: nil) as? [String: Any],
          let entities = plist["system-entities"] as? [[String: Any]],
          let mount = entities.compactMap({ $0["mount-point"] as? String }).first
    else { die("could not open \(dmg.lastPathComponent): \(output.prefix(300))") }
    defer { _ = appcastCapture("/usr/bin/hdiutil", ["detach", mount, "-quiet"]) }

    let app = URL(fileURLWithPath: mount).appendingPathComponent("Muro.app")
    guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
    else { detachAndDie(mount, "no Muro.app at the top of the DMG") }
    guard info["CFBundleIdentifier"] as? String == "com.mrrockysl.muro" else { detachAndDie(mount, "the app in the DMG is not Muro") }
    guard let version = info["CFBundleShortVersionString"] as? String,
          let build = info["CFBundleVersion"] as? String
    else { detachAndDie(mount, "the Muro in the DMG has no version") }
    guard let key = info["SUPublicEDKey"] as? String, !key.isEmpty else {
        detachAndDie(mount, "the Muro in the DMG has no SUPublicEDKey, so it was built before 6.4 or without build-app.sh")
    }
    let (signed, why) = appcastCapture("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
    guard signed == 0 else { detachAndDie(mount, "the Muro in the DMG does not verify: \(why)") }
    return MuroInDMG(
        version: version,
        build: build,
        minimumSystem: info["LSMinimumSystemVersion"] as? String ?? "14.0",
        publicKey: key,
        feed: info["SUFeedURL"] as? String ?? ""
    )
}

private func detachAndDie(_ mount: String, _ message: String) -> Never {
    _ = appcastCapture("/usr/bin/hdiutil", ["detach", mount, "-quiet"])
    die(message)
}

// MARK: - Helpers

/// Sparkle's sign_update: given, or the one SwiftPM put in .build/artifacts.
private func findSignUpdate(_ given: String?) -> String {
    let manager = FileManager.default
    if let given {
        let path = NSString(string: given).expandingTildeInPath
        guard manager.isExecutableFile(atPath: path) else { die("no sign_update at \(path)") }
        return path
    }
    let tail = "artifacts/sparkle/Sparkle/bin/sign_update"
    var candidates: [String] = []
    let here = URL(fileURLWithPath: manager.currentDirectoryPath)
    candidates.append(here.appendingPathComponent(".build/\(tail)").path)
    candidates.append(here.appendingPathComponent("Muro/.build/\(tail)").path)
    if var folder = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent() {
        while folder.path != "/" {
            if folder.lastPathComponent == ".build" {
                candidates.append(folder.appendingPathComponent(tail).path)
                break
            }
            folder = folder.deletingLastPathComponent()
        }
    }
    if let found = candidates.first(where: { manager.isExecutableFile(atPath: $0) }) { return found }
    die("sign_update not found. Pass --sign-update PATH (Sparkle's, in .build/\(tail))")
}

/// Runs a command and returns its exit code and everything it printed.
private func appcastCapture(_ launchPath: String, _ arguments: [String]) -> (Int32, String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: launchPath)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do { try process.run() } catch { die("failed to run \(launchPath): \(error.localizedDescription)") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

private func firstMatch(_ pattern: String, in text: String) -> String? {
    guard let regex = try? NSRegularExpression(pattern: pattern),
          let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          let range = Range(match.range(at: 1), in: text)
    else { return nil }
    return String(text[range])
}

/// The HTTP status and size of a download, following GitHub's redirect.
private func headLength(_ url: URL) -> (Int, Int64?) {
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
    request.httpMethod = "HEAD"
    var result: (Int, Int64?) = (0, nil)
    let done = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: request) { _, response, _ in
        if let http = response as? HTTPURLResponse {
            let length = http.value(forHTTPHeaderField: "Content-Length").flatMap { Int64($0) }
            result = (http.statusCode, length)
        }
        done.signal()
    }.resume()
    done.wait()
    return result
}
