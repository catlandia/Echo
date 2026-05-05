#pragma once

#include "echo/memory.h"

#include <string>
#include <unordered_map>

namespace echo {

struct State {
    float mood = 0.0f;
    float arousal = 0.5f;
    std::unordered_map<std::string, float> suspicion_of;
    std::unordered_map<std::string, float> needs = {
        {"food",  0.2f},
        {"water", 0.2f},
        {"sleep", 0.2f},
    };
    std::string current_attention;
};

// Wiring representation is design-doc §11 Q4 (open question). Modeled here as a
// map of named interpretive pathways with activation weights, sufficient for the
// personality loop to round-trip in alpha. Replace once the formal representation
// is decided.
struct Wiring {
    std::unordered_map<std::string, float> pathways;

    float pathway(const std::string& name) const;
    void reinforce(const std::string& name, float delta);
};

struct Villager {
    std::string name;
    MemoryStore history;
    State state;
    Wiring wiring;
    // Strangeness counter — events the deep brain could not classify (SSR-tier
    // fallback). The full strangeness ledger as a viewable menu stat is §10.2 (later);
    // this is the raw counter the alpha needs to track now.
    int strangeness_count = 0;
};

}  // namespace echo
