#pragma once
#import <Foundation/Foundation.h>
#include <cstddef>
#include <mutex>

namespace vninput::macos {
// The writer accepts only operational metadata. It never accepts text input.
class DiagnosticLog {
public:
    explicit DiagnosticLog(NSString* path, std::size_t maxBytes = 1024 * 1024);
    bool write(NSString* event, NSDictionary* fields = nil);
private:
    NSString* path_;
    NSISO8601DateFormatter* clock_;
    std::size_t maxBytes_;
    std::mutex mutex_;
};
void startDiagnostics();
void stopDiagnostics();
void recordDiagnostic(NSString* event, NSDictionary* fields = nil);
void noteInputEvent();
void noteActivation();
void noteDeactivation();
void recordClientFailure(NSString* phase);
// Fixed operation labels only; never pass text or exception messages.
class DiagnosticClientCall {
public:
    explicit DiagnosticClientCall(const char* phase);
    ~DiagnosticClientCall();
private:
    const char* previous_;
};
}
