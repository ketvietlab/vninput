#include "secure_input.hpp"
#import <Cocoa/Cocoa.h>
#import <IOKit/IOKitLib.h>
#include <cmath>
#include <limits>

namespace vninput::macos {
NSDictionary* secureInputSessionMetadata(id sessions)
{
    if ([sessions isKindOfClass:NSArray.class]) {
        for (id session in sessions) {
            if (![session isKindOfClass:NSDictionary.class]) continue;
            id onConsole = session[@"kCGSSessionOnConsoleKey"];
            if (![onConsole isKindOfClass:NSNumber.class] || ![onConsole boolValue]) continue;
            id value = session[@"kCGSSessionSecureInputPID"];
            const double number = [value isKindOfClass:NSNumber.class] ? [value doubleValue] : 0;
            const bool valid = std::isfinite(number) && number > 0 &&
                number <= std::numeric_limits<int>::max() && std::floor(number) == number;
            return @{@"secureInputSessionProbe": @"available", @"secureInputPIDHint": @(valid ? static_cast<int>(number) : 0)};
        }
    }
    return @{@"secureInputSessionProbe": @"unavailable"};
}

NSDictionary* secureInputSessionHint()
{
    const io_registry_entry_t root = IORegistryGetRootEntry(kIOMainPortDefault);
    if (!root) return secureInputSessionMetadata(nil);
    id sessions = CFBridgingRelease(IORegistryEntryCreateCFProperty(root, CFSTR("IOConsoleUsers"), kCFAllocatorDefault, 0));
    IOObjectRelease(root);
    NSMutableDictionary* result = [secureInputSessionMetadata(sessions) mutableCopy];
    const pid_t pid = [result[@"secureInputPIDHint"] intValue];
    if (pid > 0) {
        NSRunningApplication* app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        result[@"secureInputAppIDHint"] = app.bundleIdentifier ? app.bundleIdentifier : @"";
    }
    return result;
}
}
