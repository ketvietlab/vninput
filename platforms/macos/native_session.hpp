#pragma once
#include "native_settings.hpp"
#include <vninput/engine.hpp>
#import <Carbon/Carbon.h>

namespace vninput::macos {
struct EventOutcome { bool consumed = false; bool toggle = false; };
}

@interface VNInputInputSession : NSObject
@property(nonatomic, readonly) NSString* markedText;
- (void)activate:(id<IMKTextInput>)client settings:(const vninput::Settings&)settings;
- (void)activate:(id<IMKTextInput>)client settings:(const vninput::Settings&)settings
    applicationID:(NSString*)applicationID;
- (void)configure:(const vninput::Settings&)settings;
- (vninput::macos::EventOutcome)handleEvent:(NSEvent*)event client:(id<IMKTextInput>)client;
// With secureInput set, every key reaches the client untouched: the source is
// declared ASCII-capable and must behave as a plain layout in password fields.
- (vninput::macos::EventOutcome)handleEvent:(NSEvent*)event client:(id<IMKTextInput>)client
    secureInput:(BOOL)secureInput;
- (void)commitForClient:(id<IMKTextInput>)client;
- (void)deactivate:(id<IMKTextInput>)client;
- (void)close;
@end
