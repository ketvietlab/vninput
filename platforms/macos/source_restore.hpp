#pragma once
#include <string>

namespace vninput::macos {
// Password fields restrict the input menu to ASCII-capable sources, which
// forces VNInput out. AppKit's own secure fields put the previous source back
// afterwards; Chromium only lifts the restriction and leaves the ASCII layout
// selected. This policy remembers a forced switch and asks for VNInput again
// once Secure Input is off. It never selects VNInput while Secure Input is on.
class SourceRestorePolicy {
public:
    // Feed one sample per source change, app activation, or pending poll.
    // Returns true when the caller should select VNInput now.
    bool observe(bool selected, bool secureInput, const std::string& sourceID);
    bool pending() const { return pending_; }
private:
    bool wasSelected_ = false;
    bool wasSecure_ = false;
    bool pending_ = false;
    std::string forcedTo_;
};
// Main thread only; started by the input-method process, not by tests.
void startSourceRestore();
}
