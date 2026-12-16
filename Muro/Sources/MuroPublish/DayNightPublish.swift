import AVFoundation
import Foundation
import MuroKit

// muro-publish daynight <folder> [--upload]
//
// Publishes day and night live wallpapers to their own section of the server,
// beside the live wallpapers (see `HostedDayNight` in MuroKit):
//
//   daynight.json                                    the list, merged with the live one
//   daynight/<pair id>/<day|night>/<version>/<file>  each one's files
//
// <folder> holds plan.json and, for every pair, a folder of its files:
//
//   plan.json                  {"pairs": [{"id": "<lower case uuid>", "slug": "island-house",
//                                 "title": "Island House", "category": "Nature", "order": 0}, ...]}
//   <slug>/day/master.mov      the day one's full video
//   <slug>/day/p720.mov        its 720p preview
//   <slug>/day/thumb.jpg       its card picture
//   <slug>/night/...           the same for the night one
//
// Every pair's category must be one the live catalog.json has. Every pair
// already live and not in <folder> is carried over untouched, and a list that
// cannot be read stops the publish rather than being taken for an empty one.
//
// The DEFAULT is a dry run: nothing leaves this Mac without --upload.

private struct DayNightPlan: Decodable {
    struct Pair: Decodable {
        var id: String
        var slug: String
        var title: String
        var category: String
        var order: Int?
    }
    var pairs: [Pair]
}

/// The live list, or nil when the server has none yet. Anything else that
/// stops it being read ends the publish.
private func fetchLiveDayNight(_ url: URL) -> HostedDayNight.List? {
    guard let (status, data) = fetchForDayNight(url) else {
        die("could not read the live \(HostedDayNight.listName). Nothing published.")
    }
    if status == 404 { return nil }
    guard status == 200 else { die("the live \(HostedDayNight.listName) answered HTTP \(status). Nothing published.") }
    guard let list = try? JSONDecoder().decode(HostedDayNight.List.self, from: data),
          let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let rawItems = raw["wallpapers"] as? [Any],
          rawItems.count == list.wallpapers.count
    else {
        die("the live \(HostedDayNight.listName) has entries this muro-publish cannot read. Nothing published.")
    }
    return list
}

private func fetchForDayNight(_ url: URL) -> (Int, Data)? {
    var outcome: (Int, Data)?
    let done = DispatchSemaphore(value: 0)
    let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
    URLSession.shared.dataTask(with: request) { data, response, error in
        if error == nil {
            outcome = ((response as? HTTPURLResponse)?.statusCode ?? 0, data ?? Data())
        }
        done.signal()
    }.resume()
    done.wait()
    return outcome
}

/// A video's size in pixels, frame rate and length, as AVFoundation reads it.
private func dayNightVideoFacts(_ url: URL) -> (width: Int, height: Int, fps: Double, duration: Double)? {
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .video).first else { return nil }
    let size = track.naturalSize.applying(track.preferredTransform)
    let duration = asset.duration.seconds
    guard duration.isFinite, duration > 0 else { return nil }
    return (Int(abs(size.width).rounded()), Int(abs(size.height).rounded()),
            Double(track.nominalFrameRate), duration)
}

private func dayNightFileRecord(_ url: URL, name: String) -> HostedInteractive.File? {
    guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
    return HostedInteractive.File(path: name, size: Int64(data.count), sha256: HostedInteractive.sha256(data))
}

func publishDayNight(_ arguments: [String]) -> Never {
    var upload = false
    var source: URL?
    for argument in arguments {
        switch argument {
        case "--upload": upload = true
        case "--dry-run": upload = false
        case "--help", "-h":
            print("usage: muro-publish daynight <folder> [--upload]")
            exit(0)
        default:
            if argument.hasPrefix("--") { die("unknown option \(argument)") }
            guard source == nil else { die("one folder only") }
            source = URL(fileURLWithPath: argument, isDirectory: true).resolvingSymlinksInPath()
        }
    }
    guard let source else { die("usage: muro-publish daynight <folder> [--upload]") }
    guard let config = R2Config.load() else { die("no R2 config at \(R2Config.configPath)") }
    guard let base = URL(string: config.publicBaseURL) else { die("publicBaseURL is not a URL") }

    guard let planData = try? Data(contentsOf: source.appendingPathComponent("plan.json")),
          let plan = try? JSONDecoder().decode(DayNightPlan.self, from: planData)
    else { die("no readable plan.json in \(source.path)") }

    // A pair is filed under one of the categories people already see.
    guard let (catalogStatus, catalogData) = fetchForDayNight(base.appendingPathComponent("catalog.json")),
          catalogStatus == 200,
          let catalog = try? RemoteCatalog.makeDecoder().decode(RemoteCatalog.self, from: catalogData)
    else { die("could not read the live catalog.json. Nothing published.") }
    let categories = Set(catalog.wallpapers.map(\.category))

    // MARK: Read and check every pair in the folder

    let today: String = {
        let days = ISO8601DateFormatter()
        days.formatOptions = [.withFullDate]
        return days.string(from: Date())
    }()
    var local: [(pair: HostedDayNight.Pair, slug: String)] = []
    var problems: [String] = []
    for planned in plan.pairs {
        guard categories.contains(planned.category) else {
            problems.append("\(planned.title): \(planned.category) is not a category in catalog.json")
            continue
        }
        var versions: [HostedDayNight.Part: HostedDayNight.Version] = [:]
        for part in HostedDayNight.Part.allCases {
            let home = source.appendingPathComponent(planned.slug, isDirectory: true)
                .appendingPathComponent(part.rawValue, isDirectory: true)
            let masterURL = home.appendingPathComponent(HostedDayNight.masterName)
            guard let master = dayNightFileRecord(masterURL, name: HostedDayNight.masterName),
                  let preview = dayNightFileRecord(home.appendingPathComponent(HostedDayNight.previewName), name: HostedDayNight.previewName),
                  let thumbnail = dayNightFileRecord(home.appendingPathComponent(HostedDayNight.thumbnailName), name: HostedDayNight.thumbnailName)
            else {
                problems.append("\(planned.title) / \(part.rawValue): needs \(HostedDayNight.masterName), \(HostedDayNight.previewName) and \(HostedDayNight.thumbnailName) in \(home.path)")
                continue
            }
            guard let facts = dayNightVideoFacts(masterURL) else {
                problems.append("\(planned.title) / \(part.rawValue): \(HostedDayNight.masterName) is not a video AVFoundation can read")
                continue
            }
            versions[part] = HostedDayNight.Version(
                version: HostedDayNight.version(master: master, preview: preview, thumbnail: thumbnail),
                width: facts.width, height: facts.height, fps: facts.fps, duration: facts.duration,
                master: master, preview: preview, thumbnail: thumbnail
            )
        }
        guard let day = versions[.day], let night = versions[.night] else { continue }
        let pair = HostedDayNight.Pair(
            id: planned.id, title: planned.title, category: planned.category,
            order: planned.order, added: today, day: day, night: night
        )
        guard HostedDayNight.isUsable(pair) else {
            problems.append("\(planned.title): not publishable (id lower case letters, digits and dashes, a title up to 80 letters, both videos readable and under the size limits)")
            continue
        }
        local.append((pair, planned.slug))
    }
    let ids = local.map(\.pair.id)
    if Set(ids).count != ids.count { problems.append("plan.json has an id twice") }
    if !problems.isEmpty { die("nothing published:\n  " + problems.joined(separator: "\n  ")) }
    guard !local.isEmpty else { die("no pairs in \(source.path)") }
    let slugs = Dictionary(local.map { ($0.pair.id, $0.slug) }, uniquingKeysWith: { first, _ in first })

    // MARK: Merge with what is live

    let listURL = base.appendingPathComponent(HostedDayNight.listName)
    let live = fetchLiveDayNight(listURL)
    if live == nil { print("No \(HostedDayNight.listName) on the server yet: this starts it.") }
    var merged = live?.wallpapers ?? []
    var added: [String] = [], updated: [String] = [], unchanged: [String] = []
    var toUpload: [(pair: String, part: HostedDayNight.Part, version: HostedDayNight.Version)] = []
    for (incoming, _) in local {
        var pair = incoming
        if let index = merged.firstIndex(where: { $0.id == pair.id }) {
            // The day it first went up stays, whatever today is.
            pair.added = merged[index].added
            if merged[index] == pair {
                unchanged.append(pair.title)
            } else {
                for part in HostedDayNight.Part.allCases
                where merged[index].version(part).version != pair.version(part).version {
                    toUpload.append((pair.id, part, pair.version(part)))
                }
                merged[index] = pair
                updated.append(pair.title)
            }
        } else {
            merged.append(pair)
            added.append(pair.title)
            for part in HostedDayNight.Part.allCases { toUpload.append((pair.id, part, pair.version(part))) }
        }
    }
    merged = HostedDayNight.sorted(merged)
    let carried = merged.count - local.count

    print("\(merged.count) day and night live wallpapers (\(added.count) new, \(updated.count) updated, \(unchanged.count) unchanged, \(carried) carried over)")
    var total: Int64 = 0
    for pair in merged {
        let day = pair.day, night = pair.night
        print("  \(pair.order.map(String.init) ?? "-")  \(pair.title)  [\(pair.category)]  added \(pair.added)  day \(day.width)x\(day.height) \(String(format: "%.1f", day.duration)) s, night \(night.width)x\(night.height) \(String(format: "%.1f", night.duration)) s")
    }
    for (pair, part, version) in toUpload {
        for file in [version.master, version.preview, version.thumbnail] {
            total += file.size
            let size = ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)
            print("  upload \(HostedDayNight.serverFolder)/\(pair)/\(part.rawValue)/\(version.version)/\(file.path)  \(size)")
        }
    }
    print("  upload \(HostedDayNight.listName)")
    print("To send: \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))")

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let listData = try? encoder.encode(HostedDayNight.List(wallpapers: merged)) else {
        die("could not write the list")
    }
    let localCopy = source.appendingPathComponent(HostedDayNight.listName)

    guard upload else {
        print("Dry run: nothing uploaded. Run again with --upload.")
        exit(0)
    }

    // MARK: Upload: the files first, the list last

    do {
        for (pair, part, version) in toUpload {
            guard let slug = slugs[pair] else { continue }
            let home = source.appendingPathComponent(slug, isDirectory: true)
                .appendingPathComponent(part.rawValue, isDirectory: true)
            for file in [version.master, version.preview, version.thumbnail] {
                let key = "\(HostedDayNight.serverFolder)/\(pair)/\(part.rawValue)/\(version.version)/\(file.path)"
                try r2Put(
                    file: home.appendingPathComponent(file.path), key: key,
                    contentType: file.path.hasSuffix(".jpg") ? "image/jpeg" : "video/quicktime",
                    cacheControl: "public, max-age=31536000, immutable",
                    config: config
                )
                print("  sent \(key)")
            }
        }
        try listData.write(to: localCopy, options: .atomic)
        try r2Put(
            file: localCopy, key: HostedDayNight.listName,
            contentType: "application/json", cacheControl: "public, max-age=60", config: config
        )
        print("  sent \(HostedDayNight.listName)")
    } catch {
        die("upload failed: \(error)")
    }
    print("Live: \(listURL.absoluteString)")
    exit(0)
}
