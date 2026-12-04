#pragma once
#import <Foundation/Foundation.h>

namespace vninput::macos {
// Advisory session metadata, not proof of which process enabled Secure Input.
// Never return usernames, session identifiers, or other registry properties.
NSDictionary* secureInputSessionMetadata(id sessions);
NSDictionary* secureInputSessionHint();
}
