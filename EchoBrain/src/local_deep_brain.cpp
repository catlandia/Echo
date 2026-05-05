#include "echo/brain.h"

#include <algorithm>
#include <string>

namespace echo {

namespace {

struct Concept {
    const char* kind;
    const char* pathway;
    float       weight;
    float       mood_delta;
    float       suspicion_delta;
};

constexpr Concept kConcepts[] = {
    {"punch",  "threat",     8.0f, -0.6f,  0.7f},
    {"theft",  "ownership",  7.0f, -0.5f,  0.8f},
    {"stare",  "watched",    4.0f, -0.2f,  0.4f},
    {"teabag", "dignity",    9.0f, -0.8f,  0.9f},
    {"gift",   "kindness",   5.0f,  0.5f, -0.2f},
    {"betray", "betrayal",  10.0f, -0.9f,  0.9f},
};

const Concept* find_concept(const std::string& kind) {
    for (const auto& c : kConcepts) {
        if (kind == c.kind) return &c;
    }
    return nullptr;
}

}  // namespace

Interpretation LocalDeepBrain::interpret(const Event& e, Villager& v) {
    Interpretation r{};

    if (const Concept* c = find_concept(e.kind)) {
        v.history.encode(e, c->weight);
        v.wiring.reinforce(c->pathway, 0.2f);
        v.state.mood = std::clamp(v.state.mood + c->mood_delta, -1.0f, 1.0f);
        if (!e.actor.empty()) {
            auto& s = v.state.suspicion_of[e.actor];
            s = std::clamp(s + c->suspicion_delta, 0.0f, 1.0f);
        }
        v.state.arousal = std::min(1.0f, v.state.arousal + 0.3f);
        v.state.current_attention = c->pathway;

        r.handled = true;
        r.weight = c->weight;
        r.note = std::string("deep-brain (local): concept '") + c->pathway + "' applied";
        return r;
    }

    // Genuinely unknown to the local concept library. Encode as SSR-tier
    // (Strange Situation Reaction) per design-doc §3.3. The formal SSR system is
    // a later feature; this is the alpha-level placeholder so unknown events do
    // not silently vanish.
    constexpr float kSSRWeight = 6.0f;
    v.history.encode(e, kSSRWeight);
    v.wiring.reinforce("strangeness", 0.15f);
    v.state.arousal = std::min(1.0f, v.state.arousal + 0.2f);
    if (!e.actor.empty()) {
        auto& s = v.state.suspicion_of[e.actor];
        s = std::clamp(s + 0.3f, 0.0f, 1.0f);
    }
    v.state.current_attention = "strangeness";
    v.strangeness_count += 1;

    r.handled = true;
    r.weight = kSSRWeight;
    r.note = "deep-brain (local): SSR-tier — '" + e.kind + "' has no concept match";
    return r;
}

}  // namespace echo
