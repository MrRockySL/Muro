# Security Policy

## Supported versions

| Version | Supported |
| ------- | --------- |
| 6.4.x   | Yes |
| < 6.4   | Please update |

Only the latest release receives security fixes. Updates are published on the
[Releases](https://github.com/MrRockySL/Muro/releases) page.

## Reporting a vulnerability

Please do not publish vulnerability details in a public issue.

Use GitHub's private reporting page:
[Report a vulnerability](https://github.com/MrRockySL/Muro/security/advisories/new)

If private reporting is unavailable, open a normal issue asking to be contacted
privately, without including details of the vulnerability.

Muro is maintained by one person. The target is an initial reply within 7 days
and a fix, mitigation, or clear response within 30 days for a confirmed issue.
Credit will be given in the release notes unless you prefer otherwise.

## What Muro can and cannot do

Muro is a native macOS live-wallpaper app. This section documents the access it
uses so that you can make an informed decision before installing it.

### Permissions and system access

The current app does not request microphone, camera, Screen Recording,
Accessibility, Full Disk Access, or administrator permission. It does not run
as root. It can ask for System Audio Recording, only when you show an
interactive wallpaper that moves with sound (see **Interactive wallpapers**
below), and since 6.4 for permission to show notifications, only when you turn
on update notifications (see **Updates** below), and to control Apple Music and
Spotify, only after you turn on **Match the Song** (see **Match the Song**
below).

The main app is signed with no entitlements and is not sandboxed. The embedded
wallpaper extension's only declared entitlement is the App Sandbox entitlement.
The main app uses normal user-level access to:

- Show wallpaper windows on connected displays
- Read videos that you explicitly choose to import
- Store downloaded wallpapers, imported videos, preferences, and playlists
- Observe display sleep, screen lock, its wallpaper windows' visibility, and
  power state
- Register Muro as a login item only when you enable **Launch at Login**
- Set your Mac's screen saver, and how long it waits, when you ask it to
- Copy screen savers you import into `~/Library/Screen Savers`, and move ones you
  delete from there to the Trash
- Keep your downloaded wallpapers in a folder you choose, when you set
  **Download Folder**
- Set Apple's still pictures, its drawn wallpapers and your own screen savers
  through macOS's wallpaper store, when you pick one
- Read the position, size, layer and opacity of on-screen windows, never their
  names or contents, and only while **Play only on desktop** or **Replay on
  Clear Desktop** is on, or an interactive wallpaper is shown
- Run an interactive wallpaper's page, tell it where the pointer is, and tell
  it how loud the Mac's sound is, only while an interactive wallpaper is shown
- Answer `muro://` links from other apps, which can switch to a live wallpaper
  already in your Library and pause or resume (see **Links from other apps**
  below)
- Keep your likes, playlists, automations, Library list, some settings and your
  own live wallpapers in a folder you pick in your own cloud, only when you turn
  on **Sync with Your Cloud** (see **Cloud sync** below)
- Since 6.4, read which song is playing, only while **Match the Song** is on
  (see **Match the Song** below)
- Since 6.4, put a newer version of Muro in place of itself when you press
  **Update**, only where your account can already write (see **Updates**
  below)

Imported videos stay on your Mac and Muro never uploads them. With **Sync with
Your Cloud** on, Muro copies them into the cloud folder you picked, and your
cloud app uploads them from there.

While Muro's menu-bar panel is open, it temporarily observes global left-click
and right-click events so it can close the panel when you click elsewhere. It
handles the Escape key locally. It does not record or upload those events.

### Windows on your screen

Since 5.0, **Play only on desktop** and **Replay on Clear Desktop** need to know
whether a window is open on each screen. While either is on, Muro asks macOS for
the window list about twice a second, and again straight after a click, an app
switch, a hide, a launch, a quit or a Space change. It reads each window's
position, size, layer and opacity, which macOS gives any app without a
permission prompt, and it never reads window titles or contents. Muro has no
Screen Recording permission, so macOS does not hand it titles at all.

For the same reason, Muro observes global mouse-up events while either switch is
on: a click is the earliest sign that a window is about to open, close or
minimise. Only the fact that a click happened is used, never where it landed or
on what, and key events are never observed. Nothing here is stored or uploaded,
and with both switches off, which is the default, none of it runs.

### Desktop picture

Muro plays video in its own window seated under the desktop icons, which macOS
knows nothing about. So the desktop picture underneath stayed whatever it had
been, and quitting Muro left you looking at a picture you replaced weeks ago,
or at nothing at all.

Muro sets your desktop picture to a still frame of the wallpaper it is playing,
per display, and keeps it in step with every playlist and automation step. The
frames live in `~/Library/Application Support/Muro/DesktopStills`.

This started on macOS 15 and earlier, where the menu bar takes its colour from
the desktop picture and was sampling the wrong image. It runs on every version
now, because a Mac with no picture behind the video has a black desktop the
moment Muro is not running.

Your own desktop picture is read and recorded in
`~/Library/Application Support/Muro/desktop-tint.json` before anything is
written, and put back when the wallpaper is removed. Muro restores only its own
change: if you pick a new picture yourself in System Settings, that is your
choice and Muro leaves it alone. It also skips any display whose wallpaper is
being driven by Muro's lock-screen extension.

This is disclosed because the desktop picture is state outside Muro's own data
directories.

### Quarantine removal on Muro's own bundle

Since 3.0, Muro removes the `com.apple.quarantine` extended attribute from its
own application bundle and the wallpaper extension inside it. It does this at
launch, and again before registering the extension, and only when the attribute
is actually present.

This is disclosed because it changes state outside Muro's own data directories.
The reason: a DMG downloaded through a browser is quarantined, the flag is
inherited by the embedded extension, and macOS then refuses to load that
extension, so lock-screen wallpapers silently fail to apply. Muro is not
sandboxed, so it can clear the flag on itself.

The scope is deliberately narrow. Muro only ever touches paths inside its own
bundle, only that one attribute, and it removes rather than adds. It does not
alter Gatekeeper settings, system policy, or any other application. Removing
the attribute does not bypass the first-launch approval you already gave; it
only stops macOS treating the already-approved bundle's inner components as
untrusted downloads.

If macOS is running Muro from a translocated read-only copy (Gatekeeper path
randomisation, which happens when an app is opened from inside a DMG rather
than from Applications), Muro detects that, changes nothing, and tells you to
move it to Applications.

### Lock-screen integration

On macOS 26 or newer, Muro can register its bundled, sandboxed wallpaper
extension. When you apply a lock-screen wallpaper, the main app:

- Copies the selected video and thumbnail into the extension's local container.
  A playlist or automation hard links each step's video there instead, so a
  step takes no extra disk space; a wallpaper kept on another drive is copied
- Backs up and updates the user-level macOS wallpaper stores, `Index.plist` and
  `Index2.plist`
- Registers the extension with macOS when macOS does not know it yet, and looks
  for its own running extension in the list of processes, so it can have macOS
  start it again
- Restarts Apple's `WallpaperAgent` so the change takes effect

Muro attempts to restore the previous wallpaper settings if applying fails and
when you remove its lock-screen wallpaper.

Since 6.0, Muro also handles Macs set to **Use Screen Saver: Automatic** in
System Settings, Wallpaper, Screen Saver, which is how a new Mac starts. There
macOS keeps one wallpaper for the desktop, the lock screen and the screen saver.
Before Muro sets one of those places on such a Mac, it switches it to **Custom**
in the same stores, keeping what is on screen, so each place keeps its own
wallpaper. Muro does not switch it back to Automatic.

A lock screen set from Muro leaves your own picture on the desktop. macOS keeps
one wallpaper per display for the desktop and the lock screen together, so Muro
stays in that place and shows your picture on the desktop itself. To do that it
reads the picture file macOS names as that display's desktop picture, wherever
you keep it, and keeps a screen-sized copy in
`~/Library/Application Support/Muro/OwnDesktop`, recorded in
`own-desktop.json`. The copy is handed to Muro's extension, which draws it on
the desktop, and it is deleted when the lock screen comes off. If the picture
is in Desktop, Documents, Downloads or on another drive, macOS may ask you
first whether Muro may read it. Only one still picture is read this way, never
a folder, and a picture of your own only for a display where Muro plays nothing
on the desktop.

If you then set another picture in System Settings or Finder on a display where
Muro is only the lock screen, Muro notices, copies the new picture the same
way, and writes its lock screen back into the wallpaper stores, restarting
`WallpaperAgent` once. The backup of those stores learns your newest picture,
so removing the lock screen gives that one back. Where Muro also plays on that
display's desktop, a picture you set in System Settings takes the lock screen
and Muro lets it go. This is disclosed because it reads a file of yours outside
Muro's own data directories and writes macOS's wallpaper stores again without a
click in Muro.

The extension also answers macOS when it asks what the lock wallpaper looks
like as a still picture. macOS keeps that picture on the Preboot volume and
draws it on the login screen, before anything of Muro's is running. The image
is a frame of the wallpaper you chose and nothing else; Muro hands it over and
macOS decides where it is stored. Answering was added because refusing left the
login screen showing a picture from whatever wallpaper had last been exported
successfully, which could be months old.

This feature depends on private macOS wallpaper interfaces, including
`WallpaperExtensionKit` and runtime-only wallpaper types. Apple can change these
interfaces without notice, so future macOS releases may require compatibility
fixes.

### Screen saver

Since 5.0, Muro can be your screen saver as well as your desktop and lock
screen. macOS keeps all three in the same user-level wallpaper stores, and it
files the screen saver under a role it calls `idle`, so applying one writes the
same `Index.plist` and `Index2.plist` described above and takes the same backups
first. The screen saver is one setting for the whole Mac rather than one per
display, because macOS has no per-display screen saver.

Muro checks at launch that it still holds the screen saver it recorded, and puts
it back if macOS has given it to something else. That check exists because
replacing **Muro.app** while Muro is running makes macOS drop the wallpaper
extension and hand the screen saver to Apple's aerials, and macOS does not hand
it back on its own.

Settings has a **Start Screen Saver** row that sets how long your Mac waits
before the screen saver begins. It writes the key `idleTime` in the
`com.apple.screensaver` preferences domain, for the current user and the current
host, which is the single place macOS keeps that setting and the same place
System Settings writes it. This is disclosed because that preference is state
outside Muro's own data directories. Muro writes only that one key, only when
you change that row, and it writes **Never** as `0`, which is how macOS itself
records it. No other key, domain, user or host is touched, and nothing is read
from or written to the preference unless you open Settings.

### Apple section

Since 6.0, the Apple section lists Apple's aerials, Dynamic Wallpapers and
screen savers. To build that list Muro reads Apple's own catalogues on your Mac,
in `/Library/Application Support/com.apple.idleassetsd/Customer`,
`/System/Library/Desktop Pictures`, `/System/Library/AssetsV2`,
`/System/Library/Wallpapers` and `/System/Library/ExtensionKit/Extensions`, and
the screen savers in `/Library/Screen Savers` and `~/Library/Screen Savers`. It
only reads these folders and never writes into them. An aerial macOS has already
downloaded is played from where it is. macOS deletes its aerials whenever it
wants the space, so one that a playlist or an automation uses is also copied
beside your other wallpapers while macOS still has it.

Aerials and still pictures download from Apple's servers, at the addresses
those catalogues give, and only when you choose **Download**, **Preview** or
**Set Wallpaper**. Before that, an aerial's card picture is read from Apple's
server: the video's index and one frame, never the whole file. The card pictures
of still pictures, drawn wallpapers and screen savers come from
`cdn.murowallpaper.com`, and so do Apple's eight screen savers, which are Muro's
own 4K recordings.

Still pictures and drawn wallpapers can only be shown by macOS, so
**Set Wallpaper** writes them into the user-level wallpaper stores described
under Lock-screen integration, as the same record System Settings writes. Muro
keeps a list of what it set in
`~/Library/Application Support/Muro/macos-wallpapers.json`, so **Remove** can
give the place back. Downloaded aerials and still pictures are kept beside your
other wallpapers, so they follow **Download Folder**.

### Screen savers you import

Since 6.0, the Library's import bar takes `.saver` screen savers, such as
XScreenSaver. Muro copies the one you choose into `~/Library/Screen Savers`,
where macOS looks for screen savers, and leaves your original where it was.
Deleting one from the Library moves it to the Trash, as System Settings does.
Only screen savers in your own `~/Library/Screen Savers` can be deleted from
Muro.

A `.saver` is code written by someone else, and Muro never loads one into
itself. When an imported screen saver has no picture of its own, Muro runs it
for about 20 seconds in a separate helper process, `muro-saver-picture`, in a
hidden window off every screen, and keeps one frame as its card picture in
`~/Library/Caches/Muro/AppleAerials`. A screen saver that crashes or hangs takes
only the helper down. The helper is not sandboxed, and macOS runs the same code
whenever that screen saver is in use, so only import screen savers you trust.

### Interactive wallpapers

Since 6.1, a wallpaper can be an interactive wallpaper: a web page on the
desktop instead of a video. Muro has a few of its own, and the Library's
import bar takes yours, as an HTML page or a folder with one in it. Muro copies
what you choose into `Interactive` in its own library folder and leaves your
original where it was. None of this runs unless an interactive wallpaper is on
your desktop or open on its page in Muro: no web view is made and nothing is
listened to.

Since 6.2, Muro's own interactive wallpapers come from Muro's server, the same
place as the live wallpapers. Muro downloads a wallpaper's files only when you
press Download or Preview, into `Hosted Interactive` in its own library folder,
and checks each file against the size and SHA-256 in the server's list before
using it. They run under the same rules as a page you import.

**The page.** An interactive wallpaper is shown by macOS's own web engine
(WebKit), in separate processes that macOS sandboxes. A page you import is code
written by someone else, so Muro keeps what it can reach small:

- It can read its own folder and nothing else on your Mac.
- Every request to the internet (`http`, `https`, `ws`, `wss`, `ftp`) is blocked
  before it leaves, and the page cannot go to another address. Muro's own
  interactive wallpapers ask the internet for nothing.
- It keeps nothing between runs: no cookies, no storage, no cache.
- It cannot open a window, show a dialog, or use the camera or the microphone.
- It never gets the keyboard, and it gets no real mouse events either: the
  wallpaper window lets every click through to your desktop.

**The pointer.** A wallpaper window cannot see the mouse, so while an
interactive wallpaper is shown, Muro observes global mouse-move events and
left clicks and tells the page where the pointer is on that display, but only
while the pointer is over the desktop itself. When it moves over an app window
the page is told only that the pointer has gone, and a click is passed on only
when it lands on the desktop. Muro checks this from the position and layer of
on-screen windows, never their names or contents. The page is told a position
between 0 and 1 and nothing about what is under it. Key events are never
observed. Nothing is stored or uploaded.

**The sound.** A page can ask to move with the sound your Mac is playing. The
first time one does, macOS asks whether Muro may record system audio, and
without your yes the page hears silence. With it, Muro taps the Mac's sound
output (a Core Audio process tap, macOS 14.2 or later), measures how loud 64
frequency bands are about forty times a second, and gives the page those 64
numbers. The sound itself is never kept, written to disk or sent anywhere, and
the page never receives it. Muro listens only while a page that asked for sound
is on screen and moving: it stops when the wallpaper is paused, covered, or
removed, when the Mac is locked or the display sleeps. You can take the
permission back in System Settings > Privacy & Security > Screen & System Audio
Recording.

A page still uses your Mac's processor, graphics chip and memory, more than a
video does, and a badly written one can use a lot. Only import interactive
wallpapers you trust.

### Links from other apps

Since 6.1, Muro registers the `muro://` link scheme, so a script, a Shortcut or
another app can change the live wallpaper without opening Muro. macOS lets any
app open such a link, and a web page can too, once you click **Open Muro** when
the browser asks. This is disclosed because something outside Muro can now
change what Muro shows, without a click in Muro. So a link is held to what is
safe from a page:

- There are three links and nothing else is answered. `muro://set` switches the
  desktop, the lock screen or the screen saver to a live wallpaper that is
  already in your Library, on a display that is connected. `muro://pause` and
  `muro://resume` do what the menu bar's pause does.
- A link never downloads, imports or deletes anything, and it changes no
  setting.
- A link cannot set what macOS shows itself: Apple's still pictures, drawn
  wallpapers and screen savers. Those are set in Muro only.
- A link never opens a window and never shows a message. Muro sends nothing
  back to whoever opened the link, so a link cannot be used to read what is in
  your Library or anything else on your Mac.
- Links are carried out one at a time, in the order they came. At most 16 wait
  and the rest are ignored, and a link longer than 1,024 characters is not read
  at all.

A link that sets the lock screen or the screen saver does the same work as
setting it in Muro, which is described under **Lock-screen integration**: the
video is copied to the extension, the wallpaper stores are written and
`WallpaperAgent` is restarted. Setting a live wallpaper from a link also stops
a playlist or automation playing in that place, as setting one by hand does.

A link that is ignored, or that could not be finished, is written to the
macOS log (subsystem `com.mrrockysl.muro`, category `links`) with the link's
own text and the reason. Nothing is uploaded.

To turn links off, run
`defaults write com.mrrockysl.muro linksOff -bool true`. Muro then ignores
every link. A link can still start Muro when it is not running, because macOS
opens the app before Muro sees the link.

### Download Folder

Since 6.0, Settings has a **Download Folder** row. If you choose a folder, Muro
moves your downloaded wallpapers into a folder called `Muro Wallpapers` inside
it, marks that folder with a small hidden `.muro-wallpapers` file so it is never
mistaken for someone else's, and puts a symbolic link to it in place of
`~/Library/Application Support/Muro/Masters`. **Default** moves them back.

This is disclosed because that folder is outside Muro's own data directories.
Uninstalling Muro does not remove it: delete `Muro Wallpapers` yourself if you
no longer want the videos.

### Cloud sync

Settings has a **Sync with Your Cloud** switch, and it is off. Until you turn
it on and pick a folder, none of what follows runs and Muro touches no cloud
folder.

When you pick a folder, Muro makes a folder called `Muro Sync` inside it, marks
it with a small hidden `.muro-sync` file so it is never mistaken for someone
else's, and reads and writes only inside it. Muro has no server and no account
for this. Your cloud app (iCloud Drive, Google Drive, OneDrive, Dropbox or any
other) carries the files between your Macs, and sync adds no new network
requests to the ones listed under **Network access**. macOS may ask whether
Muro may use the files your cloud app manages the first time it reaches the
folder.

Each Mac writes one file of its own in `Muro Sync/Macs` and reads the others'.
The file is named after an id made from that Mac's hardware id, scrambled with
SHA-256 so it cannot be read back. It holds the Mac's name as you set it in
System Settings, the Muro version, and your likes, playlists, automations, the
wallpapers you hid, the list of live wallpapers in your Library, and these
settings: Appearance, Menu
Bar Icon, Language, Default Quality, Playback Speed, Live Wallpaper Sound,
Pause After and Replay on Clear Desktop. What plays on each screen, the lock
screen and the screen saver, and every other setting stay on each Mac.

Live wallpapers from Explore, Muro's own interactive wallpapers and static
wallpapers never go into the folder: each Mac downloads them from
`cdn.murowallpaper.com`. Videos, interactive wallpapers and, since 6.4, pictures
you added yourself exist nowhere else, so their files are copied into
`Muro Sync/Live Wallpapers`, `Muro Sync/Interactive` and `Muro Sync/Pictures`,
and every Mac checks each copy against the size and SHA-256 listed in the Mac
file before using it. An interactive wallpaper that
arrives this way runs under the same rules as one you import.

The folder must be your own. Every Mac that picks it gets the same likes,
playlists, automations, Library and settings, so a folder shared with someone
else would mix your Muro with theirs, and deleting a live wallpaper from the
Library deletes it on every Mac that syncs there.

Muro keeps what it needs between rounds in
`~/Library/Application Support/Muro/Sync`. Before sync takes anything away or
writes over anything on this Mac, it saves a copy of `library.json`,
`playlists.json`, `automations.json`, `config.json` and your likes in
`Sync/Backups`, and keeps the last ten. Turning sync off leaves everything on
this Mac as it is and leaves the `Muro Sync` folder in your cloud for your
other Macs. Uninstalling Muro does not remove that folder: delete it yourself
when no Mac uses it any more.

### Most Loved

Since 6.3 every heart counts toward **Most Loved**: the row of the live
wallpapers people love most on Home, the number of hearts on each card, and the
Most Loved order in Explore. For that, Muro sends to `likes.murowallpaper.com`,
Muro's own server on Cloudflare Workers:

- A random identifier Muro makes for itself the first time it needs one, kept
  in Muro's preferences as `heartsID`. It is not made from your Mac, your Apple
  Account or anything else about you. With **Sync with Your Cloud** on, your
  Macs share one, so a heart given on two of them counts once. When a Mac takes
  the shared one, Muro asks the server to move the hearts of its old identifier
  to it.
- The identifiers of the wallpapers you heart or stop hearting, a few seconds
  after you do. The first time 6.3 opens, the hearts you gave before are sent
  once, so they count too.

Only Muro's own wallpapers are sent: catalog live wallpapers, their colours and
their day and night pairs, static wallpapers and Muro's own interactive
wallpapers. The identifiers of your own videos, your own interactive wallpapers
and Apple's wallpapers are never sent. The server stores one heart per
identifier and wallpaper, with the time it arrived, and keeps no IP address.
Every five minutes it writes the counts to `cdn.murowallpaper.com/likes.json`,
which lists only wallpapers in Muro's own lists, and that file is what every
Muro reads. Hearts that could not be sent yet wait in Muro's preferences until
the server takes them.

To stop sending hearts, run
`defaults write com.mrrockysl.muro sendHearts -bool false`. The numbers still
show, and your hearts stop counting toward them. Hearts already sent stay
counted.

### Match the Song

Since 6.4, live wallpapers can follow the song you are playing. **Match the
Song** is off until you turn it on in Settings, and while it is off none of
what follows happens. What it listens to has two switches: **Music Apps**, on,
for Apple Music, Spotify, YouTube Music and other music apps, and **Browsers**,
off, for songs on any other website.

- **Apple Music and Spotify.** Muro reads the notices both apps send to the
  whole Mac when a song starts, pauses or stops. When one of them is open, macOS
  asks you once whether Muro may control it. If you allow it, Muro asks the app
  which song is playing and how far into it it is, and the buttons in Muro's
  menu bar panel play, pause and change the song. If you do not, the notices
  alone are used.
- **YouTube Music, other music apps and browsers.** Since macOS 15.4, macOS says
  what an app is playing only to Apple's own programs. So Muro starts macOS's own
  `/usr/bin/perl`, which loads a small library from inside Muro
  (`Contents/Frameworks/MuroNowPlaying.dylib`, whose source is
  `Muro/NowPlaying/MuroNowPlaying.m`). Through a private macOS framework,
  MediaRemote, it reads the one Now Playing item Control Center shows as well:
  its title, artist, album, length, position and picture, and which app it comes
  from. It never reads web pages, addresses, tabs or history. It runs only while
  Match the Song is on, one of its two switches is on and a browser or a music
  app is open, it ends when Muro does, it asks for no permission, and it keeps
  nothing and uses no network itself. A button you press in Muro's menu bar panel
  goes through it too, and only while that app is the one playing. To know which
  apps are music apps, Muro reads the category each open app gives itself.
- **What leaves your Mac.** To find a song and its cover, Muro asks Apple's
  public music search, `itunes.apple.com`, with the song's title and artist, and
  for a song in Spotify it asks `open.spotify.com` with the song's Spotify
  identifier. The covers come from the picture servers those answers name. While
  a look that shows the words is chosen, Muro asks `lrclib.net` for them with
  the title, artist, album and length. No account and no identifier goes with
  any of these.
- **Videos that are not songs.** With **Browsers** off, only what comes from
  YouTube Music, from another music app, or from a website that names an album,
  is looked up, and every other title stays on your Mac. With **Browsers** on,
  Muro cannot know whether a video is a song without asking, so the title and
  channel of a video between 30 seconds and 15 minutes long go to Apple's music
  search when it plays. The answers are kept in memory only, until Muro quits.

Colours, covers, words and the videos Muro makes of them are kept in
`~/Library/Caches/Muro/Songs`, the newest ones only.

### Screen Time

Since macOS 27.2, Screen Time counts video an app shows on the screen as time
spent in that app, so a live wallpaper counted as hours in Muro that nobody spent
there. Since 6.4, Muro and its wallpaper extension keep their own playback out of
that report: inside their own processes, the two private calls that make it
(`_startVideoUsage` and `_stopVideoUsage` of `USVideoUsage`) do nothing. Muro
reads and changes no Screen Time setting or record, no other app is affected, and
Muro is still counted like any app while its window is in front. On a macOS
without those calls, nothing is changed.

### Updates

Since 6.4, Muro can update itself. It uses Sparkle 2.11.0, an MIT-licensed
update framework (see [`Muro/THIRD_PARTY_NOTICES.md`](Muro/THIRD_PARTY_NOTICES.md)),
with Sparkle's own windows, its automatic checks and its automatic downloads
all turned off. Muro decides when to look and shows every step itself.

- **Looking.** About 20 seconds after Muro opens, then about once an hour, when
  it comes to the front after 15 minutes or more without a look, and when you
  press **Check for Updates** or **Check Now**, Muro reads
  `https://cdn.murowallpaper.com/appcast.xml`, a short list naming the newest
  version. Sparkle's system profile is off, so nothing about your Mac is sent
  with it.
- **Nothing downloads by itself.** A new version shows as a card on Home, in the
  menu bar panel and in Settings, and as a blue dot on the menu bar icon. It is
  downloaded only when you press **Update**, and **Cancel** stops it.
- **Every update is checked.** The disk image comes from that version's GitHub
  release. Before it is opened, its EdDSA signature is checked against the
  public key inside your copy of Muro, and an update that does not match is
  rejected. The private key exists only on the developer's Mac. The new app's
  own code seal is checked as well.
- **Putting it in.** Muro quits, Sparkle's helper puts the new Muro in place of
  the old one, running as your user, and Muro opens again. Muro never asks for
  an administrator password. When it runs from a disk image, from a folder your
  account cannot write to, or from a temporary copy macOS made of it, it checks
  GitHub's Releases API instead and its **Download** button opens the disk
  image in your browser, as versions before 6.4 did.
- **The list is not signed, only the updates are.** Changing the list could make
  Muro say a new version exists, but **Update** installs only an update signed
  with the developer's key, and **Download** only ever opens Muro's own GitHub
  releases.
- **The wallpaper extension.** The first time a new version opens, if the earlier
  version's wallpaper extension is still running and the wallpaper store names
  Muro, Muro ends that extension, its own account's and no other, so macOS
  starts the new one. If macOS has not started it within two seconds, Muro
  restarts `WallpaperAgent`, the same step it takes at launch when the extension
  is missing.
- **Notifications.** Muro asks once, in its own card on Home, whether you want a
  notification when a new version is out. macOS's own permission box appears
  only when you press **Turn On** there, or turn on **Update Notifications** in
  Settings. Muro asks to show alerts only, never sounds or badges, and sends one
  notification per new version and nothing else.

While an update downloads and installs, Sparkle keeps it in
`~/Library/Caches/com.mrrockysl.muro/org.sparkle-project.Sparkle`. It writes a
few settings of its own, such as the time of the last check, into the
`com.mrrockysl.muro` preferences domain.

Two hidden settings exist for testing updates, both unset by default:
`updateFeedURL` points Muro at another list, and `updateCheckSeconds` makes it
look more often, at most every 30 seconds. Like every preference, they can be
changed by anything that runs as you, and the signature check above still
applies to whatever such a list names.

### Network access

With its default catalog, the current app makes unauthenticated HTTPS requests
to:

- `cdn.murowallpaper.com`, Muro's own domain in front of Cloudflare R2, for the
  wallpaper catalog, thumbnails, previews, and wallpaper downloads, and since
  6.0 the Apple section's card pictures and its 4K screen saver recordings
- Since 6.4, `cdn.murowallpaper.com` also for `appcast.xml`, the list of Muro
  versions, and GitHub's release downloads for the disk image of a version you
  install with **Update** (see **Updates**)
- GitHub's Releases API to check for a newer Muro version, since 6.4 only where
  Muro cannot update itself
- Since 6.0, Apple's own servers, only for the Apple section: an aerial's index
  and one frame for its card, and the aerials and still pictures you choose to
  download
- Since 6.3, `likes.murowallpaper.com`, Muro's own server, for the hearts
  described in **Most Loved**, whose counts come from `cdn.murowallpaper.com`
- Since 6.4, only while **Match the Song** is on, `itunes.apple.com` and
  `open.spotify.com` for the song's name and cover, the picture servers they
  name, and `lrclib.net` for its words (see **Match the Song**)

Before 4.0 those requests went to a shared `pub-<id>.r2.dev` address. That
hostname is common to every Cloudflare R2 bucket, so networks that block it
block all of them at once, and Explore arrived empty for the people behind such
a filter. The old address still answers, so copies of Muro older than 4.0 keep
working.

The catalog URL can be changed through macOS preferences. A custom catalog can
therefore provide wallpaper URLs on different hosts.

The catalog is checked when Muro launches and when it returns to the foreground.
The update check is described in **Updates**: about once an hour, and when you
ask for it. Before 6.4 it ran at launch, when Muro returned to the foreground
and at most once every six hours, read the latest release's notes for
**What's New**, and only offered the download: you installed the disk image
yourself.
Visible catalog thumbnails load automatically. An available preview downloads
for an undownloaded item the first time you open it or after its cached copy has
been removed. The full video downloads only when you choose **Preview** or
**Download**.

Cloudflare, GitHub and, when you use the Apple section, Apple receive normal
connection information such as your IP address. Muro has no account system,
advertising, analytics, telemetry, or third-party crash-reporting service.
Apart from the hearts described in **Most Loved** and the questions described in
**Match the Song**, it sends no separate payload
and does not intentionally upload imported video contents, preferences, or
diagnostic logs.

### Data stored on your Mac

Muro stores local data in:

- `~/Library/Application Support/Muro` for downloaded and imported wallpapers,
  thumbnails, configuration, playlists, lock-screen state, and wallpaper-store
  backups, and since 6.3 `likes.json`, the Most Loved counts last read
- `~/Library/Caches/Muro/Previews` for a preview cache capped at 200 MB
- `~/Library/Caches/Muro/Thumbnails` for catalog thumbnails, kept so each loads
  only once
- `~/Library/Caches/Muro/AppleAerials` for the Apple section's card pictures and
  the details read about each aerial
- `~/Library/Caches/Muro/Share` for at most one hard link to the wallpaper you
  last shared, emptied at launch
- Since 6.4, `~/Library/Caches/com.mrrockysl.muro/org.sparkle-project.Sparkle`
  for an update while it downloads and installs (see **Updates**)
- Since 6.4, `~/Library/Caches/Muro/Songs` for what Match the Song makes and
  finds (see **Match the Song**)
- The folder you choose with **Download Folder**, if you choose one
- The `com.mrrockysl.muro` preferences domain for interface and catalog
  settings, and since 6.3 the Most Loved identifier and the hearts still to be
  sent
- The wallpaper extension's container for staged lock-screen files and its
  local diagnostic log
- `~/Library/Application Support/Muro/lockscreen-diagnostics.log`, written on
  every lock-screen apply

The extension log records technical lifecycle events such as process IDs,
wallpaper and display identifiers, requested dimensions, and errors. Since 3.0
it is size-capped rather than growing without limit.

The lock-screen diagnostics log records the macOS version, the wallpaper and
target identifiers, whether the extension was registered, whether the wallpaper
stores kept the change, and whether macOS acknowledged it. It exists so a
failure report can be answered. Since 4.0 it is written on every apply rather
than only on a failure, because an apply that reported success and did nothing
used to leave no record at all. It is capped at 32 KB and, like the extension
log, contains no video contents and is never uploaded.

The extension also writes a small `acquire-receipt.json` inside its own
container, holding the identifier of the wallpaper macOS last asked it for, the
time, and whether a frame was drawn. Muro reads it to tell an apply that macOS
genuinely collected apart from one it only wrote down. It is a single record,
overwritten each time, and is never uploaded.

### Dependencies and release contents

Since 6.4 the Swift package has one external dependency, Sparkle, pinned to
version 2.11.0 exactly. SwiftPM fetches Sparkle's own release archive and checks
it against the checksum in Sparkle's package manifest. Muro embeds Sparkle's
framework without its two XPC services, which only sandboxed apps use, and signs
it again with Muro's own ad-hoc signature. Everything else is Apple system
frameworks. Parts of the wallpaper extension are derived from the MIT-licensed
Phosphene project. Both are documented in
[`Muro/THIRD_PARTY_NOTICES.md`](Muro/THIRD_PARTY_NOTICES.md).

The source tree includes developer command-line tools for preparing and
publishing wallpapers. Those tools and the developer's Cloudflare credentials
are not included in the released **Muro.app**.

## Verifying or building Muro

You can inspect and compile the tagged source:

```bash
git clone https://github.com/MrRockySL/Muro.git
cd Muro
git checkout v6.4
swift build -c release --package-path Muro
```

You can verify the current app bundle's internal code seal:

```bash
codesign --verify --deep --strict --verbose=2 "/Applications/Muro.app"
```

Muro uses an ad-hoc signature. Anyone can modify and ad-hoc sign another copy,
so this check does not establish provenance or an Apple Developer ID identity.
Building the complete app and DMG also requires Xcode and the bundled wallpaper
assets expected by `Muro/build-app.sh`.

## Known security-relevant limitations

- Releases are ad-hoc signed and are not notarized by Apple.
- Hardened Runtime is not enabled.
- Release builds are created manually and are not reproduced through CI.
- The main app is not sandboxed.
- Lock-screen support depends on private macOS interfaces.
- The Apple section reads Apple's own catalogues and writes Apple's own
  wallpaper records, which Apple can change without notice.
- Imported `.saver` screen savers are third-party code: macOS runs them as your
  screen saver, and Muro's picture helper runs them briefly, without a sandbox.
- An imported interactive wallpaper is third-party code. It runs in macOS's web
  engine, held to its own folder and off the internet, but it is not reviewed
  by anyone.
- Any app, and any web page you let open Muro, can send `muro://` links. A link
  can only switch to a live wallpaper already in your Library, pause or resume,
  and links are on unless you turn them off.
- Since 6.4, updates are signed with one EdDSA key kept on the developer's Mac.
  Anyone holding that key could sign an update every copy of Muro would accept.
  If the key were lost, Muro could no longer update itself, and the next version
  would have to be installed from its disk image.
- Muro trusts the URLs and metadata supplied by the default HTTPS catalog.
  The catalog and wallpaper assets have no separate cryptographic signatures,
  hashes, or host pinning.
- A failed lock-screen operation could temporarily change wallpaper settings,
  although Muro keeps backups and attempts rollback.
