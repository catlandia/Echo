#include "echo/simulation.h"

#include <algorithm>
#include <chrono>

namespace echo {

namespace {

// xorshift64* — small, deterministic, no <random> include. Enough for attention
// noise per §5. Outcome decisions never call this.
std::uint64_t xorshift64(std::uint64_t& s) {
    s ^= s >> 12;
    s ^= s << 25;
    s ^= s >> 27;
    return s * 2685821657736338717ULL;
}

}  // namespace

Villager& Simulation::add_villager(std::string name) {
    Villager v;
    v.name = name;
    villagers_.push_back(std::move(v));
    by_name_[villagers_.back().name] = villagers_.size() - 1;
    return villagers_.back();
}

Villager* Simulation::find(const std::string& name) {
    const auto it = by_name_.find(name);
    if (it == by_name_.end()) return nullptr;
    return &villagers_[it->second];
}

int Simulation::dispatch(const Event& e) {
    int count = 0;
    auto run_one = [&](Villager& v) {
        const auto first = cheap_.interpret(e, v);
        if (!first.handled) {
            (void)deep_.interpret(e, v);
        }
        ++count;
    };

    if (Villager* r = find(e.recipient)) run_one(*r);
    for (const auto& w : e.witnesses) {
        if (w == e.recipient) continue;
        if (Villager* wv = find(w)) run_one(*wv);
    }
    return count;
}

void Simulation::tick(float dt_seconds) {
    for (auto& v : villagers_) {
        v.history.decay(dt_seconds);
    }
}

bool Simulation::gossip(const std::string& teller_name,
                        const std::string& listener_name,
                        const std::string& subject) {
    Villager* teller   = find(teller_name);
    Villager* listener = find(listener_name);
    if (!teller || !listener) return false;

    auto traces = teller->history.recall_about(subject);
    if (traces.empty()) return false;

    // Pick the heaviest memory the teller has about the subject. A more nuanced
    // picker (most recent, most salient given listener relationship, etc.) is
    // worth iterating on — anchor it here for now.
    const MemoryTrace* pick = traces.front();
    for (auto* t : traces) if (t->weight > pick->weight) pick = t;

    // Derived event: hearsay. Listener's deep brain will run this through the
    // normal interpret path. We attenuate weight by 50% to reflect that gossip
    // is less load-bearing than first-hand experience — see §9.1, "Reputation
    // is per-villager, derived from each villager's memory of the player."
    Event derived = pick->event;
    derived.kind = "gossip:" + pick->event.kind;
    derived.description = teller->name + " told " + listener->name + ": "
                        + pick->event.description;
    derived.witnesses.clear();
    derived.recipient = listener->name;
    derived.at = std::chrono::steady_clock::now();

    const float derived_weight = pick->weight * 0.5f;
    listener->history.encode(derived, derived_weight);

    // The listener's wiring nudges in the same direction as if they had
    // experienced it, but more weakly. Suspicion of the original actor
    // propagates — this is how a village develops a collective story.
    if (!derived.actor.empty() && derived.actor != listener->name) {
        auto& s = listener->state.suspicion_of[derived.actor];
        s = std::clamp(s + 0.15f, 0.0f, 1.0f);
    }
    return true;
}

float Simulation::attention_noise() {
    if (!instability_on_) return 0.0f;
    const std::uint64_t r = xorshift64(rng_state_);
    return static_cast<float>((r >> 11) & 0xFFFFFFu) / static_cast<float>(0x1000000u);
}

}  // namespace echo
