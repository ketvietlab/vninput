#include "diagnostics.hpp"
#include "native_settings.hpp"
#include "secure_input.hpp"
#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#include <atomic>
#include <cerrno>
#include <memory>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

namespace vninput::macos {
namespace {
std::unique_ptr<DiagnosticLog> writer;
std::unique_ptr<DiagnosticLog> availabilityWriter;
dispatch_queue_t queue;
dispatch_source_t heartbeatTimer;
NSDictionary* latestSnapshot;
NSTimeInterval snapshotTime;
std::atomic<const char*> clientPhase{"idle"};
std::atomic<unsigned long long> inputEvents{0}, activations{0}, deactivations{0}, clientFailures{0};
}
DiagnosticLog::DiagnosticLog(NSString* path, std::size_t maxBytes)
    : path_([path copy]), clock_([NSISO8601DateFormatter new]), maxBytes_(maxBytes)
{
    clock_.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
}
bool DiagnosticLog::write(NSString* event, NSDictionary* fields)
{
    std::lock_guard guard(mutex_);
    @try {
        // A central allowlist prevents accidental logging of text, key codes,
        // document contents, exception descriptions, or arbitrary client data.
        static NSSet* allowed = [NSSet setWithArray:@[@"sourceID", @"sourceEnabled", @"sourceSelected",
            @"sourceSelectCapable", @"secureEventInput", @"appID", @"appPID", @"effectiveEnabled", @"inputMethod",
            @"connectionName", @"version", @"session", @"phase", @"reason", @"uptimeSeconds",
            @"loopGapSeconds", @"sampleAgeSeconds", @"inputEvents", @"activations", @"deactivations", @"clientFailures",
            @"buildStamp", @"osVersion", @"secureInputSessionProbe", @"secureInputPIDHint", @"secureInputAppIDHint"]];
        NSMutableDictionary* row = [@{@"timestamp": [clock_ stringFromDate:NSDate.date],
            @"pid": @(getpid()), @"event": event} mutableCopy];
        for (NSString* key in fields) {
            id value = fields[key];
            if ([allowed containsObject:key] && ([value isKindOfClass:NSString.class] ||
                [value isKindOfClass:NSNumber.class])) row[key] = value;
        }
        NSData* json = [NSJSONSerialization dataWithJSONObject:row options:NSJSONWritingSortedKeys error:nil];
        if (!json || json.length > 8192) return false;
        NSString* directory = path_.stringByDeletingLastPathComponent;
        if (![[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil])
            return false;
        chmod(directory.fileSystemRepresentation, 0700);
        struct stat info{};
        if (lstat(path_.fileSystemRepresentation, &info) == 0) {
            if (!S_ISREG(info.st_mode)) return false;
            if (static_cast<std::size_t>(info.st_size) + json.length + 1 > maxBytes_) {
                NSString* first = [path_ stringByAppendingString:@".1"];
                NSString* second = [path_ stringByAppendingString:@".2"];
                rename(first.fileSystemRepresentation, second.fileSystemRepresentation);
                if (rename(path_.fileSystemRepresentation, first.fileSystemRepresentation) != 0) return false;
            }
        }
        int file = open(path_.fileSystemRepresentation, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600);
        if (file < 0) return false;
        fchmod(file, 0600);
        NSMutableData* line = [json mutableCopy];
        const char newline = '\n'; [line appendBytes:&newline length:1];
        const auto* bytes = static_cast<const char*>(line.bytes);
        std::size_t offset = 0;
        while (offset < line.length) {
            const auto count = ::write(file, bytes + offset, line.length - offset);
            if (count < 0 && errno == EINTR) continue;
            if (count <= 0) { close(file); return false; }
            offset += static_cast<std::size_t>(count);
        }
        close(file);
        return true;
    } @catch (NSException*) { return false; }
}
void recordDiagnostic(NSString* event, NSDictionary* fields)
{
    if (!queue) return; // Tests and the Settings process do not initialize logs.
    NSString* name = [event copy]; NSDictionary* metadata = [fields copy];
    dispatch_async(queue, ^{
        static bool reportedFailure = false;
        const bool okay = writer->write(name, metadata);
        // Preserve source/security transitions separately from frequent IMK
        // controller callbacks, which otherwise rotate away incident evidence.
        static NSSet* healthEvents = [NSSet setWithArray:@[@"state", @"process_start", @"server_ready",
            @"server_start_failed", @"run_loop_exit", @"workspace_event", @"client_failure"]];
        if ([healthEvents containsObject:name]) availabilityWriter->write(name, metadata);
        if (!okay && !reportedFailure) NSLog(@"VNInput: could not append operational diagnostics.");
        reportedFailure = !okay;
    });
}
void noteInputEvent() { ++inputEvents; }
void noteActivation() { ++activations; }
void noteDeactivation() { ++deactivations; }
void recordClientFailure(NSString* phase)
{
    ++clientFailures;
    recordDiagnostic(@"client_failure", @{@"phase": phase});
}
DiagnosticClientCall::DiagnosticClientCall(const char* phase) : previous_(clientPhase.exchange(phase)) {}
DiagnosticClientCall::~DiagnosticClientCall() { clientPhase.store(previous_); }
void updateDiagnosticSnapshot(NSDictionary* state)
{
    if (!queue) return;
    NSDictionary* snapshot = [state copy];
    const auto sampledAt = NSDate.timeIntervalSinceReferenceDate;
    dispatch_async(queue, ^{ latestSnapshot = snapshot; snapshotTime = sampledAt; });
}
void writeHeartbeat()
{
    // Runs on the logging queue, independently of the main IMK run loop. The
    // cached snapshot's age exposes a main-thread stall without querying a
    // potentially blocked client or AppKit from the background queue.
    NSMutableDictionary* row = latestSnapshot ? [latestSnapshot mutableCopy] : [NSMutableDictionary new];
    row[@"uptimeSeconds"] = @(NSProcessInfo.processInfo.systemUptime);
    row[@"sampleAgeSeconds"] = @(NSDate.timeIntervalSinceReferenceDate - snapshotTime);
    row[@"phase"] = [NSString stringWithUTF8String:clientPhase.load()];
    row[@"inputEvents"] = @(inputEvents.load()); row[@"activations"] = @(activations.load());
    row[@"deactivations"] = @(deactivations.load()); row[@"clientFailures"] = @(clientFailures.load());
    writer->write(@"heartbeat", row);
    availabilityWriter->write(@"heartbeat", row);
}
NSDictionary* diagnosticSnapshot()
{
    TISInputSourceRef current = TISCopyCurrentKeyboardInputSource();
    NSString* sourceID = current ? [(__bridge NSString*)TISGetInputSourceProperty(current, kTISPropertyInputSourceID) copy] : @"";
    if (current) CFRelease(current);
    bool enabled = false, selected = false, selectable = false;
    NSDictionary* filter = @{(__bridge NSString*)kTISPropertyBundleID: @"vn.vninput.inputmethod.VNInput"};
    CFArrayRef sources = TISCreateInputSourceList((__bridge CFDictionaryRef)filter, true);
    for (CFIndex index = 0; sources && index < CFArrayGetCount(sources); ++index) {
        auto source = static_cast<TISInputSourceRef>(const_cast<void*>(CFArrayGetValueAtIndex(sources, index)));
        enabled |= [(__bridge NSNumber*)TISGetInputSourceProperty(source, kTISPropertyInputSourceIsEnabled) boolValue];
        selected |= [(__bridge NSNumber*)TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelected) boolValue];
        selectable |= [(__bridge NSNumber*)TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelectCapable) boolValue];
    }
    if (sources) CFRelease(sources);
    const auto settings = [[VNInputConfiguration shared] settings];
    NSRunningApplication* app = NSWorkspace.sharedWorkspace.frontmostApplication;
    NSString* appID = app.bundleIdentifier;
    NSMutableDictionary* result = [@{@"sourceID": sourceID ? sourceID : @"", @"sourceEnabled": @(enabled), @"sourceSelected": @(selected),
        @"sourceSelectCapable": @(selectable), @"secureEventInput": @(IsSecureEventInputEnabled() != 0),
        @"appID": appID ? appID : @"",
        @"appPID": @(app ? app.processIdentifier : 0),
        @"effectiveEnabled": @(settings.enabled),
        @"inputMethod": [NSString stringWithUTF8String:toString(settings.inputMethod).data()]} mutableCopy];
    [result addEntriesFromDictionary:secureInputSessionHint()];
    return result;
}
}

@interface VNInputDiagnosticsMonitor : NSObject
- (void)sample:(NSString*)reason;
@end
@implementation VNInputDiagnosticsMonitor {
    NSTimer* _timer;
    NSDictionary* _lastState;
    NSTimeInterval _lastSample;
}
- (instancetype)init
{
    if ((self = [super init])) {
        [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(sourceChanged:)
            name:(__bridge NSString*)kTISNotifySelectedKeyboardInputSourceChanged object:nil
            suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
        [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(enabledSourcesChanged:)
            name:(__bridge NSString*)kTISNotifyEnabledKeyboardInputSourcesChanged object:nil
            suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
        NSNotificationCenter* workspace = NSWorkspace.sharedWorkspace.notificationCenter;
        for (NSString* name in @[NSWorkspaceWillSleepNotification, NSWorkspaceDidWakeNotification,
            NSWorkspaceSessionDidResignActiveNotification, NSWorkspaceSessionDidBecomeActiveNotification])
            [workspace addObserver:self selector:@selector(workspaceChanged:) name:name object:nil];
        [workspace addObserver:self selector:@selector(appChanged:) name:NSWorkspaceDidActivateApplicationNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(settingsChanged:)
            name:vninput::macos::runtimeNotification object:nil];
        __weak VNInputDiagnosticsMonitor* weakSelf = self;
        _timer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer*) { [weakSelf sample:@"poll"]; }];
        _timer.tolerance = 0.1;
        [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    }
    return self;
}
- (void)dealloc
{
    [_timer invalidate];
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}
- (void)sourceChanged:(NSNotification*)notification
{ (void)notification; dispatch_async(dispatch_get_main_queue(), ^{ [self sample:@"source_changed"]; }); }
- (void)enabledSourcesChanged:(NSNotification*)notification
{ (void)notification; dispatch_async(dispatch_get_main_queue(), ^{ [self sample:@"enabled_sources_changed"]; }); }
- (void)appChanged:(NSNotification*)notification
{ (void)notification; dispatch_async(dispatch_get_main_queue(), ^{ [self sample:@"app_changed"]; }); }
- (void)workspaceChanged:(NSNotification*)notification
{
    NSString* name = [notification.name copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        vninput::macos::recordDiagnostic(@"workspace_event", @{@"reason": name});
        [self sample:@"workspace_changed"];
    });
}
- (void)settingsChanged:(NSNotification*)notification
{ (void)notification; dispatch_async(dispatch_get_main_queue(), ^{ [self sample:@"settings_changed"]; }); }
- (void)sample:(NSString*)reason
{
    using namespace vninput::macos;
    const auto now = NSDate.timeIntervalSinceReferenceDate;
    NSDictionary* state = diagnosticSnapshot();
    updateDiagnosticSnapshot(state);
    if (![state isEqualToDictionary:_lastState] || ![reason isEqualToString:@"poll"] ||
        (_lastSample && now - _lastSample > 15)) {
        NSMutableDictionary* row = [state mutableCopy]; row[@"reason"] = reason;
        if (_lastSample) row[@"loopGapSeconds"] = @(now - _lastSample);
        recordDiagnostic(@"state", row);
        _lastState = state;
    }
    _lastSample = now;
}
@end

namespace vninput::macos {
namespace { VNInputDiagnosticsMonitor* monitor; }
void startDiagnostics()
{
    if (queue) return;
    NSString* path = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/VNInput/diagnostics.jsonl"];
    writer = std::make_unique<DiagnosticLog>(path);
    availabilityWriter = std::make_unique<DiagnosticLog>([path.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"availability.jsonl"]);
    queue = dispatch_queue_create("vn.vninput.diagnostics", DISPATCH_QUEUE_SERIAL);
    NSBundle* bundle = NSBundle.mainBundle;
    NSString* connection = [bundle objectForInfoDictionaryKey:@"InputMethodConnectionName"];
    NSString* version = [bundle objectForInfoDictionaryKey:@"CFBundleVersion"];
    recordDiagnostic(@"process_start", @{@"connectionName": connection ? connection : @"",
        @"version": version ? version : @"",
        @"buildStamp": [NSString stringWithUTF8String:__DATE__ " " __TIME__],
        @"osVersion": NSProcessInfo.processInfo.operatingSystemVersionString});
    monitor = [VNInputDiagnosticsMonitor new];
    [monitor sample:@"startup"];
    heartbeatTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(heartbeatTimer, dispatch_time(DISPATCH_TIME_NOW, 0), 60 * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_source_set_event_handler(heartbeatTimer, ^{ writeHeartbeat(); });
    dispatch_resume(heartbeatTimer);
}
void stopDiagnostics()
{
    if (!queue) return;
    dispatch_source_cancel(heartbeatTimer);
    recordDiagnostic(@"run_loop_exit");
    dispatch_sync(queue, ^{});
    monitor = nil;
}
}
