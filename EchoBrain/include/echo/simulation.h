#pragma once

#include "echo/brain.h"
#include "echo/event.h"
#include "echo/villager.h"

#include <cstdint>
#include <deque>
#include <string>
#include <unordered_map>
#include <vector>

namespace echo {

// Simulation owns villagers and dispatches events. Per §3.x of the design doc the
// simulation is the surface that produces the loop; per §5 it carries the
// instability toggle (attention noise, not outcome noise); per §9.1 alpha must
// support gossip propagation between villagers.
class Simulation {
public:
    Villager& add_villager(std::string name);
    Villager* find(const std::string& name);

    // Dispatch an event: every villager named in {recipient} ∪ {witnesses} runs
    // it through the cheap brain, with the deep brain handling anomalies. Returns
    // the number of villagers who interpreted the event.
    int dispatch(const Event& e);

    // Gossip: villager `teller` shares one of their existing memories about
    // `subject` with villager `listener`. The listener encodes a derived,
    // weight-attenuated memory (hearsay carries less weight than first-hand).
    // Returns true if a memory was actually transferred.
    bool gossip(const std::string& teller,
                const std::string& listener,
                const std::string& subject);

    // Advance simulation time by dt_seconds. Currently runs memory decay on every
    // villager. Future: ambient NPC-to-NPC events (per §9.1, alpha needs them in
    // basic form so villagers are not statues when the player is not looking).
    void tick(float dt_seconds);

    // §5 — instability toggle. When OFF the simulation is deterministic.
    // When ON, attention noise is mixed in: where a villager has multiple
    // candidate things to notice in the same event, RNG picks one. Outcomes
    // (whether a villager forgives, whether they remember the event) are NOT
    // randomized — that is a deliberate design line in the doc.
    void set_instability(bool on) { instability_on_ = on; }
    bool instability() const { return instability_on_; }
    void seed(std::uint64_t s) { rng_state_ = s ? s : 1; }

    // Internal hook for the brain layer: a stable per-call random in [0,1) when
    // instability is on, or 0 when off. Brain layer is engine-free per §8.2 so
    // it never imports <random>; the sim provides this so deep/cheap brains
    // can sample attention without coupling to the RNG type.
    float attention_noise();

    const std::deque<Villager>& villagers() const { return villagers_; }

private:
    // deque (not vector) so references returned by add_villager remain valid
    // when more villagers are subsequently added.
    std::deque<Villager> villagers_;
    std::unordered_map<std::string, std::size_t> by_name_;
    CheapBrain cheap_;
    LocalDeepBrain deep_;
    bool instability_on_ = false;
    std::uint64_t rng_state_ = 0xC0FFEE;
};

}  // namespace echo
