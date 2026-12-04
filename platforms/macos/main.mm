#import <Cocoa/Cocoa.h>
#import <InputMethodKit/InputMethodKit.h>
#include "native_settings.hpp"
#include "diagnostics.hpp"
#include "source_restore.hpp"

int main(int argc, const char* argv[])
{
    @autoreleasepool {
        if (argc == 2 && std::string_view(argv[1]) == "--config-path") {
            puts(vninput::macos::settingsPath().c_str()); return 0;
        }
        [NSApplication sharedApplication];
        vninput::macos::startDiagnostics();
        NSBundle* bundle = [NSBundle mainBundle];
        __attribute__((objc_precise_lifetime)) IMKServer* server = [[IMKServer alloc] initWithName:[bundle objectForInfoDictionaryKey:@"InputMethodConnectionName"]
            bundleIdentifier:bundle.bundleIdentifier];
        if (!server) {
            vninput::macos::recordDiagnostic(@"server_start_failed");
            vninput::macos::stopDiagnostics();
            NSLog(@"VNInput: IMKServer could not initialize its input-method connection.");
            return 1;
        }
        vninput::macos::recordDiagnostic(@"server_ready");
        [VNInputConfiguration shared];
        vninput::macos::startSourceRestore();
        [NSApp run];
        vninput::macos::stopDiagnostics();
        (void)server; // Keep the server alive for the entire run loop under ARC.
    }
    return 0;
}
