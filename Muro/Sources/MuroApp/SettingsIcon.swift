import SwiftUI
import AppKit

/// The icons in Settings, one for each row.
///
/// Each is a 30 point tile of dark glass in the row's own colour, carrying an
/// 18 point glyph: 1.5 point round strokes and a soft fill, both in the tile's
/// colour mixed halfway to white. They replace SF Symbols in plain tinted
/// squares, which read as system chrome rather than as Muro.
///
/// The geometry is the approved Figma set, "6.0 / Icon Components" in the Muro
/// App Design file, on the same 18 by 18 point grid, so every coordinate here
/// matches a node there. The glyphs are drawn rather than loaded as images, so
/// they stay sharp at any scale and nothing has to be bundled.
///
/// Download Folder came later, on 2026-09-23: drawn here on the same grid and
/// rules, and approved from a render beside the others rather than in Figma.
///
/// Replay on Clear Desktop has no tile. It belongs to the row above it, and a
/// dependent setting keeps an arrow where its icon would be.
enum SettingsIcon {
    case launchAtLogin, menuBar, dockIcon, playbackSpeed, defaultQuality, pauseAfter
    case replay, screenSaver, lowPower, lowBattery, covered, desktopOnly
    case builtInDisplay, externalDisplay, storage, downloadFolder, softwareUpdate, support
    /// Default, Light or Dark (6.0). Drawn here on the same grid and rules,
    /// like Download Folder: a circle half light and half dark.
    case appearance
    /// Menu Bar Icon (6.0): Muro's own glyph, the moon over the horizon, on
    /// a tile the colour of moonlight. Same grid and rules.
    case menuBarIcon
    /// Live Wallpaper Sound (issue #54): a speaker with two sound waves on a
    /// fuchsia tile no other row uses. Same grid and rules, approved from the
    /// design shown to the owner on 2026-10-26.
    case sound
    /// Language (issue #62): a globe, its equator and one meridian, on the
    /// blue macOS itself uses for language. Same grid and rules.
    case language
    /// Community (2026-11-13): Discord's own logo, outlined and softly filled
    /// like every other glyph, on Discord's blurple.
    case community
    /// Sync with Your Cloud (2026-11-24): a cloud holding two round arrows,
    /// idea A of the three in the Muro Figma file, on a sky blue no other row
    /// uses. Same grid and rules.
    case sync
    /// Day Starts and Night Starts (2026-12-16), for day and night live
    /// wallpapers: a sun rising over a horizon on a sunny yellow, and a
    /// crescent moon with a star over the same horizon on a night blue, so
    /// the two rows read as a pair. Same grid and rules.
    case dayStarts, nightStarts
    /// Follow Light and Dark Mode (2026-12-24), right above those two: one
    /// disc, half sun and half moon, on the silver of Appearance, since it is
    /// the Mac's own look that decides. Same grid and rules.
    case lightAndDark
    /// Match the Song (2026-12-17): two beamed notes on a song red no other
    /// row uses. Same grid and rules.
    case music
    /// What's New in 6.4 (2026-12-21): a picture, a hill and a sun in a
    /// rounded frame, for Your Own Pictures, on a lilac no other row uses.
    /// Same grid and rules, from the What's New design in the Muro Figma file.
    case pictures
    /// What's New in 6.4: three lines, each shorter than the one above, for
    /// Filter Your Library, on the teal of Auto-pause When Covered.
    case filter
    /// Auto-pause when the Mac is hot: a thermometer, on a hot orange no
    /// other row uses. Same grid and rules.
    case hot

    /// The tile's colour. Nil for the replay arrow, which has no tile.
    var tint: Color? {
        switch self {
        case .launchAtLogin: return Color(hex: 0x5B8CFF)
        case .menuBar: return Color(hex: 0x9B7BFF)
        case .dockIcon: return Color(hex: 0xFF6FAE)
        case .playbackSpeed: return Color(hex: 0xFF9A4D)
        case .defaultQuality: return Color(hex: 0x38D6A5)
        case .pauseAfter: return Color(hex: 0x7B7FFF)
        case .replay: return nil
        case .screenSaver: return Color(hex: 0x3CC4F0)
        case .lowPower: return Color(hex: 0xA3D94A)
        case .lowBattery: return Color(hex: 0xFF6464)
        case .covered: return Color(hex: 0x2EC4B6)
        case .desktopOnly: return Color(hex: 0x4D9DFF)
        case .builtInDisplay: return Color(hex: 0x3CC4F0)
        case .externalDisplay: return Color(hex: 0x3CC4F0)
        case .storage: return Color(hex: 0x9AA4B2)
        case .downloadFolder: return Color(hex: 0xFFB23F)
        case .softwareUpdate: return Color(hex: 0x45D483)
        case .support: return Color(hex: 0xFF6B8E)
        case .appearance: return Color(hex: 0xB9C2D0)
        case .menuBarIcon: return Color(hex: 0xF5C451)
        case .sound: return Color(hex: 0xE763FF)
        case .language: return Color(hex: 0x3F9BFF)
        case .community: return Color(hex: 0x5865F2)
        case .sync: return Color(hex: 0x5AB4FF)
        case .dayStarts: return Color(hex: 0xFFCF33)
        case .nightStarts: return Color(hex: 0x4A7DFF)
        case .lightAndDark: return Color(hex: 0xB9C2D0)
        case .music: return Color(hex: 0xFC3C5F)
        case .pictures: return Color(hex: 0x9B71FF)
        case .filter: return Color(hex: 0x2EC4B6)
        case .hot: return Color(hex: 0xFF7A45)
        }
    }

    /// The glyph's colour: the tint mixed halfway to white.
    var glyphColor: Color {
        switch self {
        case .launchAtLogin: return Color(hex: 0xADC6FF)
        case .menuBar: return Color(hex: 0xCDBDFF)
        case .dockIcon: return Color(hex: 0xFFB7D6)
        case .playbackSpeed: return Color(hex: 0xFFCCA6)
        case .defaultQuality: return Color(hex: 0x9CEAD2)
        case .pauseAfter: return Color(hex: 0xBDBFFF)
        case .replay: return .muroSecondary
        case .screenSaver: return Color(hex: 0x9EE2F8)
        case .lowPower: return Color(hex: 0xD1ECA4)
        case .lowBattery: return Color(hex: 0xFFB2B2)
        case .covered: return Color(hex: 0x96E2DA)
        case .desktopOnly: return Color(hex: 0xA6CEFF)
        case .builtInDisplay: return Color(hex: 0x9EE2F8)
        case .externalDisplay: return Color(hex: 0x9EE2F8)
        case .storage: return Color(hex: 0xCCD2D8)
        case .downloadFolder: return Color(hex: 0xFFD89F)
        case .softwareUpdate: return Color(hex: 0xA2EAC1)
        case .support: return Color(hex: 0xFFB5C6)
        case .appearance: return Color(hex: 0xDCE1E8)
        case .menuBarIcon: return Color(hex: 0xFAE1A8)
        case .sound: return Color(hex: 0xF3B1FF)
        case .language: return Color(hex: 0x9FCDFF)
        case .community: return Color(hex: 0xACB2F8)
        case .sync: return Color(hex: 0xADDAFF)
        case .dayStarts: return Color(hex: 0xFFE799)
        case .nightStarts: return Color(hex: 0xA4BEFF)
        case .lightAndDark: return Color(hex: 0xDCE1E8)
        case .music: return Color(hex: 0xFE9EAF)
        case .pictures: return Color(hex: 0xCDB8FF)
        case .filter: return Color(hex: 0x96E2DA)
        case .hot: return Color(hex: 0xFFBDA2)
        }
    }

    /// The glyph's colour in each look. Dark keeps the tint mixed halfway to
    /// white (the tile is graphite but the glyph keeps its colour, owner
    /// 2026-10-02); Light puts the tint, deepened, on a white tile.
    func glyph(for look: AppearanceLook) -> Color {
        switch look {
        case .dark: return glyphColor
        case .light: return tint.map { $0.mixed(withBlack: 0.32) } ?? Color(hex: 0x6E6E73)
        }
    }

    /// How strong the soft fill inside a glyph is. The heart is filled more,
    /// so it still reads as a heart at this size.
    var softFillOpacity: Double { self == .support ? 0.4 : 0.28 }

    fileprivate func draw(_ context: GraphicsContext, color: Color) {
        func fill(_ path: Path, soft: Bool = false) {
            context.fill(path, with: .color(soft ? color.opacity(softFillOpacity) : color))
        }
        func stroke(_ path: Path, width: CGFloat = 1.5, opacity: Double = 1) {
            context.stroke(path, with: .color(color.opacity(opacity)),
                           style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        switch self {
        case .pictures:
            // A frame 14.5 by 11.5 at 1.75,3.25 with 2.25 corners, a hill
            // line across its bottom with the ground under it softly filled,
            // and a sun r 1.35 at 12.4,6.6.
            fill(Path { p in
                p.move(to: pt(2.2, 12.9))
                p.addLine(to: pt(6.3, 8.9))
                p.addLine(to: pt(9.4, 11.7))
                p.addLine(to: pt(11.5, 9.9))
                p.addLine(to: pt(15.8, 13.5))
                p.addLine(to: pt(15.8, 14))
                p.addLine(to: pt(2.2, 14))
                p.closeSubpath()
            }, soft: true)
            stroke(rect(1.75, 3.25, 14.5, 11.5, 2.25))
            stroke(Path { p in
                p.move(to: pt(2.2, 12.9))
                p.addLine(to: pt(6.3, 8.9))
                p.addLine(to: pt(9.4, 11.7))
                p.addLine(to: pt(11.5, 9.9))
                p.addLine(to: pt(15.8, 13.5))
            })
            fill(circle(12.4, 6.6, 1.35))
        case .filter:
            // Three centred lines, 12, 7.5 and 3 long, at 5.25, 9 and 12.75.
            stroke(Path { p in
                p.move(to: pt(3, 5.25))
                p.addLine(to: pt(15, 5.25))
                p.move(to: pt(5.25, 9))
                p.addLine(to: pt(12.75, 9))
                p.move(to: pt(7.5, 12.75))
                p.addLine(to: pt(10.5, 12.75))
            }, width: 1.6)
        case .music:
            // Two notes joined by a beam: soft-filled heads 4.4 by 3.5
            // centred on 5.25,13.1 and 13.25,11.6, stems up their right
            // sides, and a heavier beam rising to the right. The whole runs
            // 2.3 to 16.2 across and 2 to 15.6 down.
            let heads = Path { p in
                p.addEllipse(in: CGRect(x: 3.05, y: 11.35, width: 4.4, height: 3.5))
                p.addEllipse(in: CGRect(x: 11.05, y: 9.85, width: 4.4, height: 3.5))
            }
            fill(heads, soft: true)
            stroke(heads)
            stroke(Path { p in
                p.move(to: pt(7.45, 13.1))
                p.addLine(to: pt(7.45, 4.6))
                p.move(to: pt(15.45, 11.6))
                p.addLine(to: pt(15.45, 3.1))
            })
            stroke(Path { p in
                p.move(to: pt(7.45, 4.6))
                p.addLine(to: pt(15.45, 3.1))
            }, width: 2.25)
        case .dayStarts:
            // Half a sun, r 5, sitting on the horizon at 13.75, and three
            // rays from 6.75 to 8.5 out, straight up and 45 degrees either side.
            let sun = Path { p in
                p.move(to: pt(4, 13.75))
                p.addArc(center: pt(9, 13.75), radius: 5,
                         startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
                p.closeSubpath()
            }
            fill(sun, soft: true)
            stroke(Path { p in
                p.addArc(center: pt(9, 13.75), radius: 5,
                         startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            })
            stroke(Path { p in
                for degrees in [-90.0, -45.0, -135.0] {
                    let r = degrees * .pi / 180
                    p.move(to: pt(9 + 6.75 * cos(r), 13.75 + 6.75 * sin(r)))
                    p.addLine(to: pt(9 + 8.5 * cos(r), 13.75 + 8.5 * sin(r)))
                }
            })
            stroke(horizon)
        case .nightStarts:
            // A crescent, the circle at 7.4,7.6 r4.5 with the one at
            // 10,5.7 r3.7 taken out of it, a small four point star, and the
            // same horizon as Day Starts.
            let moon = crescent(pt(7.4, 7.6), 4.5, pt(10, 5.7), 3.7)
            fill(moon, soft: true)
            stroke(moon)
            fill(sparkle(pt(14.2, 4.4), 1.9))
            stroke(horizon)
        case .lightAndDark:
            // A disc r 4.6 at 9.75,9.35, its left half soft like a sun and
            // its right half solid like the dark side of Appearance's; three
            // rays from 6.6 to 8 out on the left, and a small star at the top
            // right.
            func half(_ left: Bool) -> Path {
                Path { p in
                    p.move(to: pt(9.75, 4.75))
                    p.addArc(center: pt(9.75, 9.35), radius: 4.6,
                             startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: left)
                    p.closeSubpath()
                }
            }
            fill(half(true), soft: true)
            fill(half(false))
            stroke(circle(9.75, 9.35, 4.6))
            stroke(Path { p in
                for degrees in [180.0, 135.0, 225.0] {
                    let r = degrees * .pi / 180
                    p.move(to: pt(9.75 + 6.6 * cos(r), 9.35 + 6.6 * sin(r)))
                    p.addLine(to: pt(9.75 + 8 * cos(r), 9.35 + 8 * sin(r)))
                }
            })
            fill(sparkle(pt(15.4, 3.7), 2.1))
        case .sync:
            // Three round lobes (the arcs of circles at 5.4,11.35 r3.15,
            // 9,8.4 r4.4 and 12.75,11.6 r2.9) on a flat base at 14.5, written
            // as curves; two arrows chasing each other round 9.05,10.55.
            let cloud = Path { p in
                p.move(to: pt(5.4, 14.5))
                p.addCurve(to: pt(2.276, 11.753), control1: pt(3.816, 14.5), control2: pt(2.478, 13.324))
                p.addCurve(to: pt(4.601, 8.303), control1: pt(2.073, 10.182), control2: pt(3.069, 8.705))
                p.addCurve(to: pt(6.965, 4.499), control1: pt(4.636, 6.699), control2: pt(5.542, 5.241))
                p.addCurve(to: pt(11.437, 4.737), control1: pt(8.388, 3.757), control2: pt(10.101, 3.848))
                p.addCurve(to: pt(13.384, 8.77), control1: pt(12.773, 5.626), control2: pt(13.519, 7.171))
                p.addCurve(to: pt(15.632, 11.919), control1: pt(14.826, 9.093), control2: pt(15.795, 10.45))
                p.addCurve(to: pt(12.75, 14.5), control1: pt(15.47, 13.388), control2: pt(14.228, 14.5))
                p.closeSubpath()
            }
            fill(cloud, soft: true)
            stroke(cloud)
            stroke(Path { p in
                p.move(to: pt(6.748, 9.712))
                p.addCurve(to: pt(8.943, 8.102), control1: pt(7.087, 8.781), control2: pt(7.953, 8.146))
                p.addCurve(to: pt(11.27, 9.515), control1: pt(9.933, 8.059), control2: pt(10.852, 8.616))
                p.move(to: pt(11.665, 8.224))
                p.addLine(to: pt(11.27, 9.515))
                p.addLine(to: pt(10.028, 8.987))
            }, width: 1.25)
            stroke(Path { p in
                p.move(to: pt(11.352, 11.388))
                p.addCurve(to: pt(9.157, 12.998), control1: pt(11.013, 12.319), control2: pt(10.147, 12.954))
                p.addCurve(to: pt(6.83, 11.585), control1: pt(8.167, 13.041), control2: pt(7.248, 12.484))
                p.move(to: pt(6.435, 12.876))
                p.addLine(to: pt(6.83, 11.585))
                p.addLine(to: pt(8.072, 12.113))
            }, width: 1.25)
        case .community:
            // 16 wide on the 18 point grid, centred; the eyes are holes.
            let logo = discordLogoPath(in: CGRect(x: 1, y: 1, width: 16, height: 16))
            context.fill(logo, with: .color(color.opacity(softFillOpacity)), style: FillStyle(eoFill: true))
            stroke(logo, width: 1.2)
        case .launchAtLogin:
            fill(circle(9, 10, 6.5), soft: true)
            stroke(Path { p in
                p.move(to: pt(4.82, 5.02))
                p.addCurve(to: pt(2.892, 12.222), control1: pt(2.728, 6.777), control2: pt(1.957, 9.655))
                p.addCurve(to: pt(9, 16.498), control1: pt(3.827, 14.789), control2: pt(6.268, 16.498))
                p.addCurve(to: pt(15.108, 12.222), control1: pt(11.732, 16.498), control2: pt(14.173, 14.789))
                p.addCurve(to: pt(13.18, 5.02), control1: pt(16.043, 9.655), control2: pt(15.272, 6.777))
            })
            stroke(Path { p in
                p.move(to: pt(9, 2))
                p.addLine(to: pt(9, 8.75))
            })
        case .menuBar:
            fill(Path { p in
                p.move(to: pt(1.75, 5.75))
                p.addCurve(to: pt(4.5, 3), control1: pt(1.75, 4.231), control2: pt(2.981, 3))
                p.addLine(to: pt(13.5, 3))
                p.addCurve(to: pt(16.25, 5.75), control1: pt(15.019, 3), control2: pt(16.25, 4.231))
                p.addLine(to: pt(16.25, 7))
                p.addLine(to: pt(1.75, 7))
                p.closeSubpath()
            }, soft: true)
            stroke(rect(1.75, 3, 14.5, 12, 2.75))
            stroke(Path { p in
                p.move(to: pt(1.75, 7))
                p.addLine(to: pt(16.25, 7))
            })
            fill(circle(11.9, 5.05, 0.8))
            fill(circle(14.05, 5.05, 0.8))
        case .dockIcon:
            fill(rect(1.75, 3, 14.5, 12, 2.75), soft: true)
            stroke(rect(1.75, 3, 14.5, 12, 2.75))
            fill(rect(4.75, 10.5, 8.5, 2.5, 1.25))
        case .playbackSpeed:
            fill(Path { p in
                p.move(to: pt(9, 10.75))
                p.addLine(to: pt(3.15, 14.13))
                p.addCurve(to: pt(4.663, 5.59), control1: pt(1.517, 11.293), control2: pt(2.155, 7.693))
                p.addCurve(to: pt(13.337, 5.59), control1: pt(7.172, 3.487), control2: pt(10.828, 3.487))
                p.addCurve(to: pt(14.85, 14.13), control1: pt(15.845, 7.693), control2: pt(16.483, 11.293))
                p.closeSubpath()
            }, soft: true)
            stroke(Path { p in
                p.move(to: pt(3.15, 14.13))
                p.addCurve(to: pt(4.663, 5.59), control1: pt(1.517, 11.293), control2: pt(2.155, 7.693))
                p.addCurve(to: pt(13.337, 5.59), control1: pt(7.172, 3.487), control2: pt(10.828, 3.487))
                p.addCurve(to: pt(14.85, 14.13), control1: pt(15.845, 7.693), control2: pt(16.483, 11.293))
            })
            stroke(Path { p in
                p.move(to: pt(9, 10.75))
                p.addLine(to: pt(12.25, 7.25))
            })
            fill(circle(9, 10.75, 1.35))
        case .defaultQuality:
            fill(Path { p in
                p.move(to: pt(5, 3))
                p.addLine(to: pt(13, 3))
                p.addLine(to: pt(16.25, 7.25))
                p.addLine(to: pt(1.75, 7.25))
                p.closeSubpath()
            }, soft: true)
            stroke(Path { p in
                p.move(to: pt(5, 3))
                p.addLine(to: pt(13, 3))
                p.addLine(to: pt(16.25, 7.25))
                p.addLine(to: pt(9, 15.5))
                p.addLine(to: pt(1.75, 7.25))
                p.closeSubpath()
            })
            stroke(Path { p in
                p.move(to: pt(1.75, 7.25))
                p.addLine(to: pt(16.25, 7.25))
                p.move(to: pt(6.9, 3))
                p.addLine(to: pt(5.75, 7.25))
                p.addLine(to: pt(9, 15.5))
                p.addLine(to: pt(12.25, 7.25))
                p.addLine(to: pt(11.1, 3))
            }, width: 1.25)
        case .pauseAfter:
            fill(circle(9, 10.25, 6.5), soft: true)
            stroke(circle(9, 10.25, 6.5))
            stroke(Path { p in
                p.move(to: pt(7, 1.75))
                p.addLine(to: pt(11, 1.75))
                p.move(to: pt(9, 1.75))
                p.addLine(to: pt(9, 3.75))
                p.move(to: pt(14.1, 4.65))
                p.addLine(to: pt(15.25, 3.5))
            })
            stroke(Path { p in
                p.move(to: pt(7.25, 8))
                p.addLine(to: pt(7.25, 12.5))
                p.move(to: pt(10.75, 8))
                p.addLine(to: pt(10.75, 12.5))
            })
        case .replay:
            stroke(Path { p in
                p.move(to: pt(5, 3.5))
                p.addLine(to: pt(5, 8.25))
                p.addCurve(to: pt(8.25, 11.5), control1: pt(5, 10.045), control2: pt(6.455, 11.5))
                p.addLine(to: pt(14.25, 11.5))
            })
            stroke(Path { p in
                p.move(to: pt(11.25, 8.5))
                p.addLine(to: pt(14.25, 11.5))
                p.addLine(to: pt(11.25, 14.5))
            })
        case .screenSaver:
            fill(Path { p in
                p.move(to: pt(4.5, 10.25))
                p.addCurve(to: pt(9, 5.75), control1: pt(4.5, 7.765), control2: pt(6.515, 5.75))
                p.addCurve(to: pt(13.5, 10.25), control1: pt(11.485, 5.75), control2: pt(13.5, 7.765))
                p.closeSubpath()
            }, soft: true)
            stroke(rect(1.75, 2.5, 14.5, 10.75, 2.5))
            stroke(Path { p in
                p.move(to: pt(9, 13.25))
                p.addLine(to: pt(9, 15.75))
                p.move(to: pt(6.25, 15.75))
                p.addLine(to: pt(11.75, 15.75))
            })
            fill(Path { p in
                p.move(to: pt(6.25, 10.25))
                p.addCurve(to: pt(9, 7.5), control1: pt(6.25, 8.731), control2: pt(7.481, 7.5))
                p.addCurve(to: pt(11.75, 10.25), control1: pt(10.519, 7.5), control2: pt(11.75, 8.731))
                p.closeSubpath()
            })
            stroke(Path { p in
                p.move(to: pt(4.25, 10.25))
                p.addLine(to: pt(13.75, 10.25))
            }, width: 1.25)
            fill(circle(5, 5.5, 0.7))
            fill(circle(13, 5.25, 0.55))
        case .lowPower:
            fill(Path { p in
                p.move(to: pt(3.25, 14.75))
                p.addCurve(to: pt(14.75, 3.25), control1: pt(3.25, 7.75), control2: pt(7.75, 3.25))
                p.addCurve(to: pt(3.25, 14.75), control1: pt(14.75, 10.25), control2: pt(10.25, 14.75))
                p.closeSubpath()
            }, soft: true)
            stroke(Path { p in
                p.move(to: pt(3.25, 14.75))
                p.addCurve(to: pt(14.75, 3.25), control1: pt(3.25, 7.75), control2: pt(7.75, 3.25))
                p.addCurve(to: pt(3.25, 14.75), control1: pt(14.75, 10.25), control2: pt(10.25, 14.75))
                p.closeSubpath()
            })
            stroke(Path { p in
                p.move(to: pt(3.25, 14.75))
                p.addLine(to: pt(10, 8))
            })
        case .lowBattery:
            fill(rect(1.75, 5.25, 12.75, 7.5, 2.25), soft: true)
            stroke(rect(1.75, 5.25, 12.75, 7.5, 2.25))
            stroke(Path { p in
                p.move(to: pt(16.5, 7.75))
                p.addLine(to: pt(16.5, 10.25))
            })
            fill(rect(3.5, 7, 2.5, 4, 0.9))
        case .hot:
            // A tube 4 wide with a round top, running into a bulb, the circle
            // at 9,12.5 r3.25, and the mercury standing high inside.
            let glass = Path { p in
                p.move(to: pt(7, 9.94))
                p.addLine(to: pt(7, 3.75))
                p.addArc(center: pt(9, 3.75), radius: 2,
                         startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
                p.addLine(to: pt(11, 9.94))
                p.addArc(center: pt(9, 12.5), radius: 3.25,
                         startAngle: .degrees(-52), endAngle: .degrees(232), clockwise: false)
                p.closeSubpath()
            }
            fill(glass, soft: true)
            stroke(glass)
            fill(circle(9, 12.5, 1.4))
            stroke(Path { p in
                p.move(to: pt(9, 12.5))
                p.addLine(to: pt(9, 6))
            }, width: 1.25)
        case .covered:
            stroke(Path { p in
                p.move(to: pt(5.25, 11.25))
                p.addLine(to: pt(3.75, 11.25))
                p.addCurve(to: pt(1.75, 9.25), control1: pt(2.645, 11.25), control2: pt(1.75, 10.355))
                p.addLine(to: pt(1.75, 4.25))
                p.addCurve(to: pt(3.75, 2.25), control1: pt(1.75, 3.145), control2: pt(2.645, 2.25))
                p.addLine(to: pt(10.75, 2.25))
                p.addCurve(to: pt(12.75, 4.25), control1: pt(11.855, 2.25), control2: pt(12.75, 3.145))
                p.addLine(to: pt(12.75, 6.25))
            }, opacity: 0.55)
            fill(rect(5.25, 6.25, 11, 9.5, 2), soft: true)
            stroke(rect(5.25, 6.25, 11, 9.5, 2))
            stroke(Path { p in
                p.move(to: pt(5.25, 8.9))
                p.addLine(to: pt(16.25, 8.9))
            }, width: 1.25)
        case .desktopOnly:
            fill(rect(1.75, 2.5, 14.5, 10.75, 2.5), soft: true)
            stroke(rect(1.75, 2.5, 14.5, 10.75, 2.5))
            stroke(Path { p in
                p.move(to: pt(9, 13.25))
                p.addLine(to: pt(9, 15.75))
                p.move(to: pt(6.25, 15.75))
                p.addLine(to: pt(11.75, 15.75))
            })
            let shape1 = Path { p in
                p.move(to: pt(7.6, 5.65))
                p.addLine(to: pt(7.6, 10.1))
                p.addLine(to: pt(11.35, 7.875))
                p.closeSubpath()
            }
            fill(shape1)
            stroke(shape1, width: 1)
        case .builtInDisplay:
            fill(rect(3, 3.25, 12, 8.75, 1.75), soft: true)
            stroke(rect(3, 3.25, 12, 8.75, 1.75))
            stroke(Path { p in
                p.move(to: pt(1.25, 14.5))
                p.addLine(to: pt(16.75, 14.5))
            })
        case .externalDisplay:
            fill(rect(1.75, 2.75, 14.5, 10, 2.25), soft: true)
            stroke(rect(1.75, 2.75, 14.5, 10, 2.25))
            stroke(Path { p in
                p.move(to: pt(9, 12.75))
                p.addLine(to: pt(9, 15.5))
                p.move(to: pt(6, 15.5))
                p.addLine(to: pt(12, 15.5))
            })
        case .storage:
            fill(rect(1.75, 9.5, 14.5, 5.75, 2), soft: true)
            stroke(Path { p in
                p.move(to: pt(3.25, 9.5))
                p.addLine(to: pt(5.25, 3.25))
                p.addLine(to: pt(12.75, 3.25))
                p.addLine(to: pt(14.75, 9.5))
            })
            stroke(rect(1.75, 9.5, 14.5, 5.75, 2))
            stroke(Path { p in
                p.move(to: pt(4.5, 12.375))
                p.addLine(to: pt(8.5, 12.375))
            })
            fill(circle(12.75, 12.375, 0.85))
        case .downloadFolder:
            let folder = Path { p in
                p.move(to: pt(1.75, 13.25))
                p.addLine(to: pt(1.75, 4.75))
                p.addQuadCurve(to: pt(3.75, 2.75), control: pt(1.75, 2.75))
                p.addLine(to: pt(6.55, 2.75))
                p.addQuadCurve(to: pt(7.75, 3.35), control: pt(7.3, 2.75))
                p.addLine(to: pt(8.55, 4.45))
                p.addQuadCurve(to: pt(9.75, 5.05), control: pt(9, 5.05))
                p.addLine(to: pt(14.25, 5.05))
                p.addQuadCurve(to: pt(16.25, 7.05), control: pt(16.25, 5.05))
                p.addLine(to: pt(16.25, 13.25))
                p.addQuadCurve(to: pt(14.25, 15.25), control: pt(16.25, 15.25))
                p.addLine(to: pt(3.75, 15.25))
                p.addQuadCurve(to: pt(1.75, 13.25), control: pt(1.75, 15.25))
                p.closeSubpath()
            }
            fill(folder, soft: true)
            stroke(folder)
            stroke(Path { p in
                p.move(to: pt(9, 7.75))
                p.addLine(to: pt(9, 12.5))
                p.move(to: pt(6.9, 10.4))
                p.addLine(to: pt(9, 12.5))
                p.addLine(to: pt(11.1, 10.4))
            })
        case .softwareUpdate:
            fill(circle(9, 9, 7), soft: true)
            stroke(circle(9, 9, 7))
            stroke(Path { p in
                p.move(to: pt(9, 5.25))
                p.addLine(to: pt(9, 12.25))
                p.move(to: pt(6.25, 9.5))
                p.addLine(to: pt(9, 12.25))
                p.addLine(to: pt(11.75, 9.5))
            })
        case .support:
            fill(Path { p in
                p.move(to: pt(9, 15.4))
                p.addCurve(to: pt(2, 6.55), control1: pt(9, 15.4), control2: pt(2, 11.4))
                p.addCurve(to: pt(5.95, 2.6), control1: pt(2, 4.35), control2: pt(3.75, 2.6))
                p.addCurve(to: pt(9, 4.35), control1: pt(7.3, 2.6), control2: pt(8.4, 3.3))
                p.addCurve(to: pt(12.05, 2.6), control1: pt(9.6, 3.3), control2: pt(10.7, 2.6))
                p.addCurve(to: pt(16, 6.55), control1: pt(14.25, 2.6), control2: pt(16, 4.35))
                p.addCurve(to: pt(9, 15.4), control1: pt(16, 11.4), control2: pt(9, 15.4))
                p.closeSubpath()
            }, soft: true)
            stroke(Path { p in
                p.move(to: pt(9, 15.4))
                p.addCurve(to: pt(2, 6.55), control1: pt(9, 15.4), control2: pt(2, 11.4))
                p.addCurve(to: pt(5.95, 2.6), control1: pt(2, 4.35), control2: pt(3.75, 2.6))
                p.addCurve(to: pt(9, 4.35), control1: pt(7.3, 2.6), control2: pt(8.4, 3.3))
                p.addCurve(to: pt(12.05, 2.6), control1: pt(9.6, 3.3), control2: pt(10.7, 2.6))
                p.addCurve(to: pt(16, 6.55), control1: pt(14.25, 2.6), control2: pt(16, 4.35))
                p.addCurve(to: pt(9, 15.4), control1: pt(16, 11.4), control2: pt(9, 15.4))
                p.closeSubpath()
            })
            stroke(Path { p in
                p.move(to: pt(4.9, 6.2))
                p.addCurve(to: pt(6.35, 4.75), control1: pt(5, 5.35), control2: pt(5.55, 4.85))
            }, width: 1.1, opacity: 0.8)
        case .appearance:
            // The left half soft, the right half solid; 3.728 is the radius,
            // 6.75, times 0.5523 for a quarter circle.
            fill(Path { p in
                p.move(to: pt(9, 2.25))
                p.addCurve(to: pt(2.25, 9), control1: pt(5.272, 2.25), control2: pt(2.25, 5.272))
                p.addCurve(to: pt(9, 15.75), control1: pt(2.25, 12.728), control2: pt(5.272, 15.75))
                p.closeSubpath()
            }, soft: true)
            fill(Path { p in
                p.move(to: pt(9, 2.25))
                p.addCurve(to: pt(15.75, 9), control1: pt(12.728, 2.25), control2: pt(15.75, 5.272))
                p.addCurve(to: pt(9, 15.75), control1: pt(15.75, 12.728), control2: pt(12.728, 15.75))
                p.closeSubpath()
            })
            stroke(circle(9, 9, 6.75))
        case .menuBarIcon:
            // The menu bar glyph's moon with a soft glow, and its horizon,
            // fitted to the set's 1.75 to 16.25 width and 1.5 point line.
            fill(circle(9, 6.75, 5.25), soft: true)
            fill(circle(9, 6.75, 3.25))
            stroke(Path { p in
                p.move(to: pt(1.75, 13.4))
                p.addCurve(to: pt(9, 12.85), control1: pt(4.25, 11.7), control2: pt(6.35, 13.8))
                p.addCurve(to: pt(16.25, 13.55), control1: pt(11.65, 11.9), control2: pt(14.15, 12.05))
            })
        case .sound:
            // The speaker, box and cone, soft fill and outline, then two waves
            // centred on its mouth. The whole runs 1.9 to 16.15 across and
            // 2.85 to 15.15 down.
            let speaker = Path { p in
                p.move(to: pt(3.65, 6.75))
                p.addLine(to: pt(5.65, 6.75))
                p.addLine(to: pt(9.4, 3.6))
                p.addLine(to: pt(9.4, 14.4))
                p.addLine(to: pt(5.65, 11.25))
                p.addLine(to: pt(3.65, 11.25))
                p.addQuadCurve(to: pt(2.65, 10.25), control: pt(2.65, 11.25))
                p.addLine(to: pt(2.65, 7.75))
                p.addQuadCurve(to: pt(3.65, 6.75), control: pt(2.65, 6.75))
                p.closeSubpath()
            }
            fill(speaker, soft: true)
            stroke(speaker)
            stroke(Path { p in
                p.addArc(center: pt(9.4, 9), radius: 3.1,
                         startAngle: .degrees(-42), endAngle: .degrees(42), clockwise: false)
            })
            stroke(Path { p in
                p.addArc(center: pt(9.4, 9), radius: 6.0,
                         startAngle: .degrees(-46), endAngle: .degrees(46), clockwise: false)
            })
        case .language:
            // The globe fills the set's 2.25 to 15.75 circle. One meridian,
            // 2.9 wide either side of the middle, and the equator across it.
            fill(circle(9, 9, 6.75), soft: true)
            stroke(circle(9, 9, 6.75))
            stroke(Path(ellipseIn: CGRect(x: 6.1, y: 2.25, width: 5.8, height: 13.5)))
            stroke(Path { p in
                p.move(to: pt(2.25, 9))
                p.addLine(to: pt(15.75, 9))
            })
        }
    }
}

struct SettingsIconView: View {
    let icon: SettingsIcon

    var body: some View {
        // Read in the body, so the tile redraws when the look changes.
        let look = Appearance.shared.look
        let glyph = icon.glyph(for: look)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        ZStack {
            if let tint = icon.tint {
                switch look {
                case .dark:
                    // Black and white: graphite glass, no colour.
                    shape.fill(Color(hex: 0x161616))
                    shape.fill(LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.05)],
                                              startPoint: .top, endPoint: .bottom))
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.04)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1)
                case .light:
                    // A white tile washed with the colour, the way macOS's own
                    // Settings icons sit on a light window.
                    shape.fill(Color.white)
                    shape.fill(LinearGradient(colors: [tint.opacity(0.26), tint.opacity(0.11)],
                                              startPoint: .top, endPoint: .bottom))
                    shape.strokeBorder(LinearGradient(colors: [tint.opacity(0.42), tint.opacity(0.16)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
            }
            Canvas { context, _ in icon.draw(context, color: glyph) }
                .frame(width: 18, height: 18)
        }
        .frame(width: 30, height: 30)
    }
}

extension Color {
    /// This colour with `amount` of black mixed in, for a tint that has to
    /// read on white.
    func mixed(withBlack amount: Double) -> Color {
        let base = NSColor(self).usingColorSpace(.sRGB) ?? NSColor(self)
        return Color(nsColor: base.blended(withFraction: amount, of: .black) ?? base)
    }
}

private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

/// Day Starts' and Night Starts' horizon, across the set's full width.
private var horizon: Path {
    Path { p in
        p.move(to: pt(1.75, 13.75))
        p.addLine(to: pt(16.25, 13.75))
    }
}

/// A crescent: the outer circle with the inner one taken out, drawn as the
/// outer circle's far side and the inner circle's near side, between the two
/// points where the circles cross.
private func crescent(_ outer: CGPoint, _ big: CGFloat, _ inner: CGPoint, _ small: CGFloat) -> Path {
    let dx = inner.x - outer.x, dy = inner.y - outer.y
    let d = (dx * dx + dy * dy).squareRoot()
    let a = (big * big - small * small + d * d) / (2 * d)
    let h = (big * big - a * a).squareRoot()
    let ux = dx / d, uy = dy / d
    let mid = pt(outer.x + a * ux, outer.y + a * uy)
    let first = pt(mid.x - h * uy, mid.y + h * ux)
    let second = pt(mid.x + h * uy, mid.y - h * ux)
    func angle(_ centre: CGPoint, _ point: CGPoint) -> Angle {
        .radians(atan2(point.y - centre.y, point.x - centre.x))
    }
    return Path { p in
        p.move(to: first)
        p.addArc(center: outer, radius: big, startAngle: angle(outer, first),
                 endAngle: angle(outer, second), clockwise: false)
        p.addArc(center: inner, radius: small, startAngle: angle(inner, second),
                 endAngle: angle(inner, first), clockwise: true)
        p.closeSubpath()
    }
}

/// A four point star, its points `size` out from the centre, its sides
/// curving in to it.
private func sparkle(_ centre: CGPoint, _ size: CGFloat) -> Path {
    Path { p in
        p.move(to: pt(centre.x, centre.y - size))
        p.addQuadCurve(to: pt(centre.x + size, centre.y), control: centre)
        p.addQuadCurve(to: pt(centre.x, centre.y + size), control: centre)
        p.addQuadCurve(to: pt(centre.x - size, centre.y), control: centre)
        p.addQuadCurve(to: pt(centre.x, centre.y - size), control: centre)
        p.closeSubpath()
    }
}

private func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
}

private func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> Path {
    Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius, style: .circular)
}
