// Tells Muro what a browser on this Mac is playing, for Match the Song (6.4):
// YouTube Music, and songs on any other site.
//
// macOS knows the title, artist, album, time and cover of what the Mac plays:
// it is what Control Center's Now Playing shows. Since macOS 15.4 it tells
// only programs of Apple's own. One of those, /usr/bin/perl, can load a
// library, so this one runs inside it, in a process of its own that Muro
// starts only while Match the Song is on and a browser is open
// (`NowPlayingHelper` in MuroKit). It asks for no permission, keeps nothing
// and sends nothing anywhere but to Muro, and it ends when Muro does.
//
// build-app.sh builds it for every kind of Mac processor and puts it in
// Muro.app/Contents/Frameworks.
//
// It writes one line of JSON to standard output each time what plays
// changes, and reads one word a line from standard input:
//
//   picture                    the cover of what plays, as a line of its own
//   play, pause, next, previous   and the app they are for
//
// `play` and `pause` are never one button: a "play or pause" sent while
// nothing plays opens the Music app and starts it. Nothing in here runs
// between two changes.

#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <math.h>
#include <unistd.h>

#define INFO(name) @"kMRMediaRemoteNowPlayingInfo" name

static dispatch_queue_t queue;
static void (*getInfo)(dispatch_queue_t, void (^)(CFDictionaryRef));
static void (*getPlaying)(dispatch_queue_t, void (^)(Boolean));
static void (*getClient)(dispatch_queue_t, void (^)(id));
static CFStringRef (*clientApp)(id);
static CFStringRef (*clientParent)(id);
static Boolean (*sendCommand)(unsigned int, CFDictionaryRef);

static NSString *lastLine;
static BOOL scheduled;
/// Counts what macOS told, so the reading a second later is for the last.
static unsigned long told;
static NSDate *pictureUntil;
/// The option that keeps macOS from opening an app for a button.
static NSString *neverOpen;

static void readSoon(double seconds);

static void writeLine(NSDictionary *fields) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:fields options:NSJSONWritingSortedKeys error:nil];
    if (!json) return;
    NSMutableData *line = [json mutableCopy];
    [line appendBytes:"\n" length:1];
    const char *bytes = line.bytes;
    size_t left = line.length;
    while (left > 0) {
        ssize_t written = write(STDOUT_FILENO, bytes, left);
        if (written <= 0) exit(0);
        bytes += written;
        left -= (size_t)written;
    }
}

static NSString *text(id value) { return [value isKindOfClass:NSString.class] ? value : @""; }

/// JSON has no infinity, which is how long a live stream is.
static void setNumber(NSMutableDictionary *fields, NSString *key, id value) {
    if ([value isKindOfClass:NSNumber.class] && isfinite([value doubleValue])) fields[key] = value;
}

/// The same for the same picture, so a cover still left from the song before
/// can be told from the new song's own.
static NSString *pictureID(NSData *data) {
    if (data.length == 0) return @"";
    uint64_t hash = 14695981039346656037ULL;
    const uint8_t *bytes = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) hash = (hash ^ bytes[i]) * 1099511628211ULL;
    return [NSString stringWithFormat:@"%016llx", hash];
}

/// Whether what plays has a song after it and one before: the page's own next
/// and previous buttons. A music site has them for every song, a video alone
/// on a page has not. Nil when macOS does not say.
static NSNumber *skips(void) {
    Class requestClass = NSClassFromString(@"MRNowPlayingRequest");
    SEL list = NSSelectorFromString(@"localSupportedCommands"), number = NSSelectorFromString(@"command");
    if (![requestClass respondsToSelector:list]) return nil;
    NSArray *commands = ((id (*)(id, SEL))[requestClass methodForSelector:list])(requestClass, list);
    if (![commands isKindOfClass:NSArray.class]) return nil;
    BOOL next = NO, previous = NO;
    for (id command in commands) {
        if (![command respondsToSelector:number]) return nil;
        unsigned int code = ((unsigned int (*)(id, SEL))[command methodForSelector:number])(command, number);
        if (code == 4) next = YES;
        if (code == 5) previous = YES;
    }
    return @(next && previous);
}

static void tell(NSDictionary *info, BOOL playing, NSString *app, NSString *parent) {
    NSData *picture = info[INFO(@"ArtworkData")];
    if (![picture isKindOfClass:NSData.class]) picture = nil;
    NSString *title = text(info[INFO(@"Title")]), *artist = text(info[INFO(@"Artist")]);
    NSString *art = pictureID(picture);

    NSMutableDictionary *fields = [@{
        @"type": @"item", @"app": app, @"parent": parent, @"playing": @(playing),
        @"title": title, @"artist": artist, @"album": text(info[INFO(@"Album")]), @"picture": art,
    } mutableCopy];
    setNumber(fields, @"duration", info[INFO(@"Duration")]);
    setNumber(fields, @"elapsed", info[INFO(@"ElapsedTime")]);
    setNumber(fields, @"rate", info[INFO(@"PlaybackRate")]);
    NSDate *stamp = info[INFO(@"Timestamp")];
    if ([stamp isKindOfClass:NSDate.class]) fields[@"at"] = @(stamp.timeIntervalSince1970);
    if (picture) {
        setNumber(fields, @"width", info[INFO(@"ArtworkDataWidth")]);
        setNumber(fields, @"height", info[INFO(@"ArtworkDataHeight")]);
    }
    if (title.length > 0) setNumber(fields, @"skips", skips());

    NSString *line = fields.description;
    if (![line isEqualToString:lastLine]) {
        lastLine = line;
        writeLine(fields);
    }

    if (!pictureUntil) return;
    // A browser hands the cover over a moment after the name.
    if (!picture && title.length > 0 && pictureUntil.timeIntervalSinceNow > 0) {
        readSoon(0.25);
        return;
    }
    pictureUntil = nil;
    writeLine(@{
        @"type": @"picture", @"title": title, @"artist": artist, @"picture": art,
        @"data": picture ? [picture base64EncodedStringWithOptions:0] : @"",
    });
}

static void readNow(void) {
    dispatch_group_t all = dispatch_group_create();
    __block NSDictionary *info = nil;
    __block BOOL playing = NO;
    __block NSString *app = @"", *parent = @"";
    dispatch_group_enter(all);
    getClient(queue, ^(id client) {
        if (client) {
            app = text((__bridge NSString *)clientApp(client));
            parent = text((__bridge NSString *)clientParent(client));
        }
        dispatch_group_leave(all);
    });
    dispatch_group_enter(all);
    getPlaying(queue, ^(Boolean is) { playing = is; dispatch_group_leave(all); });
    dispatch_group_enter(all);
    getInfo(queue, ^(CFDictionaryRef dictionary) {
        info = [(__bridge NSDictionary *)dictionary copy];
        dispatch_group_leave(all);
    });
    dispatch_group_notify(all, queue, ^{
        tell(info ?: @{}, playing, app, parent);
    });
}

/// Several things change at once when a song does: one reading for them all.
static void readSoon(double seconds) {
    if (scheduled) return;
    scheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), queue, ^{
        scheduled = NO;
        readNow();
    });
}

/// `command` to the app named, only while it is the one with something to
/// play. Sent to an app with nothing left to play, macOS opens the Music app
/// and plays there instead (seen on 22 December 2026), so that is asked
/// first, and macOS is told not to open anything.
static void control(unsigned int command, NSString *app) {
    dispatch_group_t all = dispatch_group_create();
    __block BOOL there = NO, plays = NO;
    dispatch_group_enter(all);
    getClient(queue, ^(id client) {
        there = client && [text((__bridge NSString *)clientApp(client)) isEqualToString:app];
        dispatch_group_leave(all);
    });
    dispatch_group_enter(all);
    getInfo(queue, ^(CFDictionaryRef info) {
        plays = text(((__bridge NSDictionary *)info)[INFO(@"Title")]).length > 0;
        dispatch_group_leave(all);
    });
    dispatch_group_notify(all, queue, ^{
        if (!there || !plays || !neverOpen) return;
        NSDictionary *options = @{neverOpen: @YES};
        Class requestClass = NSClassFromString(@"MRNowPlayingRequest");
        SEL find = NSSelectorFromString(@"localNowPlayingPlayerPath"), make = NSSelectorFromString(@"initWithPlayerPath:");
        SEL send = NSSelectorFromString(@"sendCommand:options:queue:completion:");
        id path = [requestClass respondsToSelector:find] ? ((id (*)(id, SEL))[requestClass methodForSelector:find])(requestClass, find) : nil;
        if (path && [requestClass instancesRespondToSelector:make] && [requestClass instancesRespondToSelector:send]) {
            id request = ((id (*)(id, SEL, id))[requestClass instanceMethodForSelector:make])([requestClass alloc], make, path);
            ((void (*)(id, SEL, unsigned int, id, id, id))[requestClass instanceMethodForSelector:send])(
                request, send, command, options, queue, ^(id a, id b) { (void)request; });
        } else {
            sendCommand(command, (__bridge CFDictionaryRef)options);
        }
    });
}

static void obey(NSString *line) {
    NSArray<NSString *> *words = [line componentsSeparatedByString:@" "];
    NSString *word = words.firstObject, *app = words.count > 1 ? words[1] : @"";
    if ([word isEqualToString:@"picture"]) {
        pictureUntil = [NSDate dateWithTimeIntervalSinceNow:2.5];
        readNow();
    } else if ([word isEqualToString:@"play"]) {
        control(0, app);
    } else if ([word isEqualToString:@"pause"]) {
        control(1, app);
    } else if ([word isEqualToString:@"next"]) {
        control(4, app);
    } else if ([word isEqualToString:@"previous"]) {
        control(5, app);
    }
}

__attribute__((visibility("default"))) void muro_now_playing(void) {
    @autoreleasepool {
        void *library = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        void (*registerFor)(dispatch_queue_t) = library ? dlsym(library, "MRMediaRemoteRegisterForNowPlayingNotifications") : NULL;
        getInfo = library ? dlsym(library, "MRMediaRemoteGetNowPlayingInfo") : NULL;
        getPlaying = library ? dlsym(library, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") : NULL;
        getClient = library ? dlsym(library, "MRMediaRemoteGetNowPlayingClient") : NULL;
        clientApp = library ? dlsym(library, "MRNowPlayingClientGetBundleIdentifier") : NULL;
        clientParent = library ? dlsym(library, "MRNowPlayingClientGetParentAppBundleIdentifier") : NULL;
        sendCommand = library ? dlsym(library, "MRMediaRemoteSendCommand") : NULL;
        CFStringRef *option = library ? dlsym(library, "kMRMediaRemoteOptionDisableImplicitAppLaunchBehaviors") : NULL;
        if (option) neverOpen = (__bridge NSString *)*option;
        if (!registerFor || !getInfo || !getPlaying || !getClient || !clientApp || !clientParent || !sendCommand) {
            writeLine(@{@"type": @"unavailable"});
            exit(0);
        }
        queue = dispatch_queue_create("com.mrrockysl.muro.now-playing", DISPATCH_QUEUE_SERIAL);

        for (NSString *name in @[@"Info", @"ApplicationIsPlaying", @"Application"]) {
            NSString *full = [NSString stringWithFormat:@"kMRMediaRemoteNowPlaying%@DidChangeNotification", name];
            [NSNotificationCenter.defaultCenter addObserverForName:full object:nil queue:nil usingBlock:^(NSNotification *note) {
                dispatch_async(queue, ^{
                    readSoon(0.06);
                    // Once more when it has settled: a page can add its next
                    // and previous buttons after it named the song, and
                    // macOS says nothing of that.
                    unsigned long mine = ++told;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), queue, ^{
                        if (mine == told) readNow();
                    });
                });
            }];
        }
        registerFor(queue);

        // Muro closing its end, by quitting or by crashing, ends this too.
        static NSMutableData *typed;
        typed = [NSMutableData data];
        static dispatch_source_t input;
        input = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0, queue);
        dispatch_source_set_event_handler(input, ^{
            char buffer[512];
            ssize_t count = read(STDIN_FILENO, buffer, sizeof buffer);
            if (count <= 0) exit(0);
            [typed appendBytes:buffer length:(NSUInteger)count];
            for (;;) {
                NSRange end = [typed rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0, typed.length)];
                if (end.location == NSNotFound) break;
                NSData *line = [typed subdataWithRange:NSMakeRange(0, end.location)];
                [typed replaceBytesInRange:NSMakeRange(0, NSMaxRange(end)) withBytes:NULL length:0];
                obey([[NSString alloc] initWithData:line encoding:NSUTF8StringEncoding] ?: @"");
            }
        });
        dispatch_resume(input);
        dispatch_async(queue, ^{ readNow(); });
    }
    CFRunLoopRun();
}
