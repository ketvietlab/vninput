#include "source_restore.hpp"
#include "diagnostics.hpp"
#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>

namespace vninput::macos {
bool SourceRestorePolicy::observe(bool selected, bool secureInput, const std::string& sourceID)
{
    if (selected) {
        pending_ = false;
    } else if (wasSelected_ && secureInput && !wasSecure_) {
        // VNInput lost selection in the same step Secure Input came on: the
        // client restricted its sources. A switch made while Secure Input was
        // already on (Terminal's Secure Keyboard Entry) is the user's choice.
        pending_ = true;
        forcedTo_ = sourceID;
    } else if (pending_ && sourceID != forcedTo_) {
        pending_ = false; // The user picked another source; respect it.
    }
    const bool restore = pending_ && !secureInput;
    if (restore) pending_ = false; // One attempt; a rejected one is not retried.
    wasSelected_ = selected;
    wasSecure_ = secureInput;
    return restore;
}
}

@interface VNInputSourceRestorer : NSObject
- (void)evaluate;
@end
@implementation VNInputSourceRestorer {
    vninput::macos::SourceRestorePolicy _policy;
    NSTimer* _timer;
}
- (instancetype)init
{
    if ((self = [super init])) {
        [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(changed:)
            name:(__bridge NSString*)kTISNotifySelectedKeyboardInputSourceChanged object:nil
            suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
        [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(changed:)
            name:NSWorkspaceDidActivateApplicationNotification object:nil];
        [self evaluate];
    }
    return self;
}
- (void)changed:(NSNotification*)notification
{ (void)notification; dispatch_async(dispatch_get_main_queue(), ^{ [self evaluate]; }); }
- (void)evaluate
{
    NSString* bundleID = NSBundle.mainBundle.bundleIdentifier;
    if (!bundleID) return;
    NSDictionary* filter = @{(__bridge NSString*)kTISPropertyBundleID: bundleID};
    NSArray* sources = CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)filter, false));
    bool selected = false;
    for (id item in sources)
        selected |= [(__bridge NSNumber*)TISGetInputSourceProperty((__bridge TISInputSourceRef)item,
            kTISPropertyInputSourceIsSelected) boolValue];
    TISInputSourceRef current = TISCopyCurrentKeyboardInputSource();
    NSString* currentID = current ? (__bridge NSString*)TISGetInputSourceProperty(current, kTISPropertyInputSourceID) : nil;
    const std::string sourceID = currentID ? currentID.UTF8String : "";
    if (current) CFRelease(current);

    const bool wasPending = _policy.pending();
    if (_policy.observe(selected, IsSecureEventInputEnabled() != 0, sourceID) && sources.count) {
        const OSStatus status = TISSelectInputSource((__bridge TISInputSourceRef)sources.firstObject);
        vninput::macos::recordDiagnostic(@"source_restore", @{@"reason": status == noErr ? @"selected" : @"rejected"});
    } else if (_policy.pending() && !wasPending) {
        vninput::macos::recordDiagnostic(@"source_restore", @{@"reason": @"pending"});
    }
    // Secure Input has no notification, so poll only while a restore is owed.
    if (_policy.pending() && !_timer) {
        __weak VNInputSourceRestorer* weakSelf = self;
        _timer = [NSTimer timerWithTimeInterval:0.25 repeats:YES block:^(NSTimer*) { [weakSelf evaluate]; }];
        _timer.tolerance = 0.05;
        [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    } else if (!_policy.pending() && _timer) {
        [_timer invalidate];
        _timer = nil;
    }
}
@end

namespace vninput::macos {
void startSourceRestore()
{
    static VNInputSourceRestorer* restorer;
    if (!restorer) restorer = [VNInputSourceRestorer new];
}
}
