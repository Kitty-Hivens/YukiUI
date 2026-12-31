// Whether an output says it can show a buffer as it is. Kept apart from the
// plugin so that it can be tried against the formats of a real screen, which
// the bench has none of.
#pragma once

#include <aquamarine/backend/Misc.hpp>
#include <drm_fourcc.h>

#include <cstdint>
#include <vector>

// A format may be listed more than once, with a modifier each time. An output
// that names no modifiers for a format, or no formats at all, leaves it to
// trying, and so does a buffer that does not say its own.
inline bool fitsOutput(uint32_t format, uint64_t modifier, const std::vector<Aquamarine::SDRMFormat>& takes) {
    if (takes.empty())
        return true;
    bool listed = false, named = false;
    for (const auto& entry : takes) {
        if (entry.drmFormat != format)
            continue;
        listed = true;
        for (const auto taken : entry.modifiers) {
            if (taken == modifier)
                return true;
            named = named || taken != DRM_FORMAT_MOD_INVALID;
        }
    }
    return listed && (!named || modifier == DRM_FORMAT_MOD_INVALID);
}
