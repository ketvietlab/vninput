#include "diagnostics.hpp"
#include "secure_input.hpp"
#include "source_restore.hpp"
#include <cstdio>
#include <sys/stat.h>
#include <unistd.h>

int main()
{
    @autoreleasepool {
        {
            using vninput::macos::SourceRestorePolicy;
            const std::string abc = "com.apple.keylayout.ABC", other = "com.apple.keylayout.US";
            // Chrome password field: forced to ABC as Secure Input comes on,
            // restored once it is off, and only once.
            SourceRestorePolicy forced;
            if (forced.observe(true, false, "vninput") || forced.observe(false, true, abc) || !forced.pending() ||
                forced.observe(false, true, abc) || !forced.observe(false, false, abc) || forced.pending() ||
                forced.observe(false, false, abc)) return 20;
            // Never restore while Secure Input is still held.
            SourceRestorePolicy held;
            held.observe(true, false, "vninput"); held.observe(false, true, abc);
            for (int i = 0; i < 5; ++i) if (held.observe(false, true, abc)) return 21;
            // The user picked a different source while locked out.
            SourceRestorePolicy chosen;
            chosen.observe(true, false, "vninput"); chosen.observe(false, true, abc);
            if (chosen.observe(false, true, other) || chosen.pending() || chosen.observe(false, false, other)) return 22;
            // A manual switch with no Secure Input, or while it was already on.
            SourceRestorePolicy manual;
            manual.observe(true, false, "vninput");
            if (manual.observe(false, false, abc) || manual.pending()) return 23;
            manual.observe(true, true, "vninput");
            if (manual.observe(false, true, abc) || manual.pending() || manual.observe(false, false, abc)) return 24;
            // The system or the user reselected VNInput first.
            SourceRestorePolicy reselected;
            reselected.observe(true, false, "vninput"); reselected.observe(false, true, abc);
            if (reselected.observe(true, false, "vninput") || reselected.pending()) return 25;
        }
        // Registry data is advisory and untrusted: only the console session's
        // numeric PID may escape. Do not log usernames or another session.
        auto hint = vninput::macos::secureInputSessionMetadata(@[
            @{@"kCGSSessionOnConsoleKey": @NO, @"kCGSSessionSecureInputPID": @77},
            @{@"kCGSSessionOnConsoleKey": @YES, @"kCGSSessionSecureInputPID": @123,
              @"kCGSSessionUserNameKey": @"must-not-be-recorded"}]);
        if (![hint[@"secureInputSessionProbe"] isEqual:@"available"] ||
            [hint[@"secureInputPIDHint"] intValue] != 123 || hint.count != 2) return 8;
        for (id invalid in @[@"123", @(-1), @1.5, @(INT64_MAX), NSNull.null]) {
            hint = vninput::macos::secureInputSessionMetadata(@[
                @{@"kCGSSessionOnConsoleKey": @YES, @"kCGSSessionSecureInputPID": invalid}]);
            if ([hint[@"secureInputPIDHint"] intValue] != 0) return 9;
        }
        for (id missing in @[NSNull.null, @{}, @[], @[@"malformed"],
            @[@{@"kCGSSessionOnConsoleKey": @NO, @"kCGSSessionSecureInputPID": @123}]]) {
            hint = vninput::macos::secureInputSessionMetadata(missing);
            if (![hint[@"secureInputSessionProbe"] isEqual:@"unavailable"] || hint[@"secureInputPIDHint"]) return 10;
        }
        NSString* directory = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSString* path = [directory stringByAppendingPathComponent:@"diagnostics.jsonl"];
        vninput::macos::DiagnosticLog log(path, 512);
        for (int i = 0; i < 25; ++i) {
            if (!log.write(@"test_event", @{@"session": @(i), @"phase": @"test",
                @"text": @"must-not-be-recorded", @"keyCode": @42, @"secureInputPIDHint": @123,
                @"kCGSSessionUserNameKey": @"must-not-be-recorded",
                @"reason": @{@"nestedContent": @"must-not-be-recorded"}})) return 1;
        }
        for (NSString* file in @[path, [path stringByAppendingString:@".1"], [path stringByAppendingString:@".2"]]) {
            struct stat info{};
            if (stat(file.fileSystemRepresentation, &info) || (info.st_mode & 0777) != 0600 || info.st_size > 512)
                return 2;
            NSString* contents = [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil];
            if ([contents containsString:@"must-not-be-recorded"] || [contents containsString:@"keyCode"]) return 3;
            for (NSString* line in [contents componentsSeparatedByString:@"\n"]) {
                if (!line.length) continue;
                NSDictionary* row = [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
                if (!row || !row[@"timestamp"] || !row[@"pid"] || !row[@"session"] || row[@"reason"] ||
                    [row[@"secureInputPIDHint"] intValue] != 123 || row[@"kCGSSessionUserNameKey"]) return 4;
            }
        }
        struct stat dirInfo{};
        if (stat(directory.fileSystemRepresentation, &dirInfo) || (dirInfo.st_mode & 0777) != 0700) return 5;
        NSString* target = [directory stringByAppendingPathComponent:@"target"];
        [@"untouched" writeToFile:target atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSString* link = [directory stringByAppendingPathComponent:@"link"];
        symlink(target.fileSystemRepresentation, link.fileSystemRepresentation);
        vninput::macos::DiagnosticLog unsafe(link);
        if (unsafe.write(@"must_not_follow_symlink")) return 6;
        if (![[NSString stringWithContentsOfFile:target encoding:NSUTF8StringEncoding error:nil] isEqualToString:@"untouched"])
            return 7;
        [[NSFileManager defaultManager] removeItemAtPath:directory error:nil];
        puts("Diagnostics: rotation, JSON, permissions, metadata filtering, session PID hints and symlink guard passed");
    }
}
