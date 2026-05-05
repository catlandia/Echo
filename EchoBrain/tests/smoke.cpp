#include "echo/simulation.h"
#include "echo/villager.h"

#include <chrono>
#include <iostream>
#include <string>
#include <vector>

using namespace echo;

namespace {

Event make_event(std::string kind,
                 std::string actor,
                 std::string recipient,
                 std::string description,
                 std::vector<std::string> witnesses = {}) {
    return Event{
        std::move(kind),
        std::move(actor),
        std::move(recipient),
        std::move(description),
        std::move(witnesses),
        {},
        std::chrono::steady_clock::now(),
    };
}

void print_state(const Villager& v, const std::string& label) {
    std::cout << "=== " << v.name << " :: " << label << " ===\n";
    std::cout << "  mood       " << v.state.mood << "\n";
    std::cout << "  arousal    " << v.state.arousal << "\n";
    std::cout << "  attention  " << (v.state.current_attention.empty() ? "(none)" : v.state.current_attention) << "\n";
    std::cout << "  strangeness_count " << v.strangeness_count << "\n";
    std::cout << "  suspicion ";
    if (v.state.suspicion_of.empty()) std::cout << " (none)";
    for (const auto& [k, s] : v.state.suspicion_of) std::cout << " " << k << "=" << s;
    std::cout << "\n  pathways  ";
    if (v.wiring.pathways.empty()) std::cout << " (none)";
    for (const auto& [k, w] : v.wiring.pathways) std::cout << " " << k << "=" << w;
    std::cout << "\n  memories   " << v.history.all().size() << "\n";
}

void heading(const std::string& s) {
    std::cout << "\n--- " << s << " ---\n";
}

}  // namespace

int main() {
    Simulation sim;

    // Authored history. Per §3.1, history is what produces personality through
    // the loop. Three of Echo's five alpha villagers, sketched here:
    Villager& greta  = sim.add_villager("Greta");
    Villager& bram   = sim.add_villager("Bram");
    Villager& astrid = sim.add_villager("Astrid");

    // Greta's father betrayed her years ago — betrayal pathway pre-active.
    greta.wiring.reinforce("betrayal", 0.4f);
    // Bram is curious by nature, watches the player out of interest, not fear.
    bram.wiring.reinforce("curiosity", 0.6f);
    // Astrid is a private person; an early home invasion left ownership salient.
    astrid.wiring.reinforce("ownership", 0.5f);

    heading("baseline");
    print_state(greta,  "before");
    print_state(bram,   "before");
    print_state(astrid, "before");

    // ---- scene 1: routine ----
    heading("scene 1 — routine morning");
    sim.dispatch(make_event("greet", "player", "Greta",  "the player says hello to Greta"));
    sim.dispatch(make_event("eat",   "Bram",   "Bram",   "Bram eats breakfast"));

    // ---- scene 2: the player teabags Greta in the square. Bram is there. ----
    heading("scene 2 — the player teabags Greta (Bram witnesses)");
    sim.dispatch(make_event("teabag", "player", "Greta",
                            "the player crouches repeatedly over Greta in the square",
                            {"Bram"}));

    // ---- scene 3: gossip. Bram tells Astrid what he saw. ----
    heading("scene 3 — Bram tells Astrid about the player");
    const bool told = sim.gossip("Bram", "Astrid", "player");
    std::cout << "  gossip transferred: " << (told ? "yes" : "no") << "\n";

    // ---- scene 4: an event with no concept. Strangeness bumps. ----
    heading("scene 4 — the player hums an unfamiliar tune at Astrid's window");
    sim.dispatch(make_event("hum", "player", "Astrid",
                            "the player stands outside Astrid's window humming a tune she doesn't know"));

    // ---- scene 5: instability toggle round-trip. Per §5 the toggle should
    //      change attention noise but not outcomes; this scene runs the same
    //      event twice with the toggle off then on, just to exercise the path.
    heading("scene 5 — instability toggle");
    sim.set_instability(false);
    const float n_off = sim.attention_noise();
    sim.set_instability(true);
    sim.seed(42);
    const float n_on  = sim.attention_noise();
    std::cout << "  instability OFF -> attention_noise = " << n_off << "\n";
    std::cout << "  instability ON  -> attention_noise = " << n_on  << "\n";
    sim.set_instability(false);

    heading("after");
    print_state(greta,  "after");
    print_state(bram,   "after");
    print_state(astrid, "after");

    return 0;
}
