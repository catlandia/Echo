#include "echo/simulation.h"
#include "echo/villager.h"

#include <chrono>
#include <cstdint>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

using namespace echo;

namespace {

Event make_event(std::string kind,
                 std::string actor,
                 std::string recipient,
                 std::vector<std::string> witnesses) {
    return Event{
        std::move(kind),
        std::move(actor),
        std::move(recipient),
        /*description*/ "",
        std::move(witnesses),
        {},
        std::chrono::steady_clock::now(),
    };
}

void print_brief(const Villager& v) {
    std::cout << "  " << v.name
              << "  mood="     << v.state.mood
              << "  arousal="  << v.state.arousal
              << "  attention=" << (v.state.current_attention.empty() ? "-" : v.state.current_attention);
    auto it = v.state.suspicion_of.find("player");
    if (it != v.state.suspicion_of.end()) std::cout << "  susp[player]=" << it->second;
    std::cout << "  mem=" << v.history.all().size();
    if (v.strangeness_count) std::cout << "  strange=" << v.strangeness_count;
    std::cout << "\n";
}

void print_full(const Villager& v) {
    std::cout << "=== " << v.name << " ===\n";
    std::cout << "  mood        " << v.state.mood << "\n";
    std::cout << "  arousal     " << v.state.arousal << "\n";
    std::cout << "  attention   " << (v.state.current_attention.empty() ? "(none)" : v.state.current_attention) << "\n";
    std::cout << "  needs       ";
    for (const auto& [k, n] : v.state.needs) std::cout << k << "=" << n << " ";
    std::cout << "\n  suspicion   ";
    if (v.state.suspicion_of.empty()) std::cout << "(none)";
    else for (const auto& [k, s] : v.state.suspicion_of) std::cout << k << "=" << s << " ";
    std::cout << "\n  pathways    ";
    if (v.wiring.pathways.empty()) std::cout << "(none)";
    else for (const auto& [k, w] : v.wiring.pathways) std::cout << k << "=" << w << " ";
    std::cout << "\n  memories    " << v.history.all().size();
    if (v.strangeness_count) std::cout << " (strangeness_count=" << v.strangeness_count << ")";
    std::cout << "\n";
}

void help() {
    std::cout <<
        "commands:\n"
        "  who                                list villagers (brief state)\n"
        "  look <name>                        full state of one villager\n"
        "  <verb> <name> [witness...]         do something to a villager as the player\n"
        "                                       cheap-brain verbs:  greet eat drink sleep work smalltalk weather\n"
        "                                       deep-brain verbs:   stare gift punch theft teabag betray\n"
        "                                       any other verb:     SSR-tier (no concept match)\n"
        "  tell <teller> <listener> <subject> gossip — teller shares a memory of subject with listener\n"
        "                                       (you may also say 'tell A B about C')\n"
        "  instability on|off                 toggle attention noise (§5)\n"
        "  seed <number>                      seed RNG for instability\n"
        "  tick <seconds>                     advance time; low-weight memories decay\n"
        "  help                               this list\n"
        "  quit                               exit\n";
}

bool process(Simulation& sim, const std::string& line) {
    std::istringstream is(line);
    std::string cmd;
    if (!(is >> cmd)) return true;

    if (cmd == "quit" || cmd == "exit") return false;
    if (cmd == "help") { help(); return true; }

    if (cmd == "who") {
        for (const auto& v : sim.villagers()) print_brief(v);
        return true;
    }

    if (cmd == "look") {
        std::string n; is >> n;
        if (auto* v = sim.find(n)) print_full(*v);
        else std::cout << "  no such villager: " << n << "\n";
        return true;
    }

    if (cmd == "tell") {
        std::string teller, listener, third, fourth;
        is >> teller >> listener >> third >> fourth;
        const std::string& subject = (third == "about" && !fourth.empty()) ? fourth : third;
        if (teller.empty() || listener.empty() || subject.empty()) {
            std::cout << "  usage: tell <teller> <listener> [about] <subject>\n";
            return true;
        }
        const bool ok = sim.gossip(teller, listener, subject);
        if (ok) {
            std::cout << "  " << teller << " told " << listener << " about " << subject << "\n";
            if (auto* v = sim.find(listener)) print_brief(*v);
        } else {
            std::cout << "  gossip failed (teller has no memory of subject, or names unknown)\n";
        }
        return true;
    }

    if (cmd == "instability") {
        std::string s; is >> s;
        if (s.empty()) {
            std::cout << "  instability: " << (sim.instability() ? "on" : "off") << "\n";
        } else {
            sim.set_instability(s == "on" || s == "1" || s == "true");
            std::cout << "  instability: " << (sim.instability() ? "on" : "off") << "\n";
        }
        return true;
    }

    if (cmd == "seed") {
        std::uint64_t n = 0;
        if (is >> n) { sim.seed(n); std::cout << "  seeded " << n << "\n"; }
        else std::cout << "  usage: seed <number>\n";
        return true;
    }

    if (cmd == "tick") {
        float secs = 1.0f;
        is >> secs;
        sim.tick(secs);
        std::cout << "  ticked " << secs << "s\n";
        return true;
    }

    // Otherwise: cmd is a verb. Recipient + witnesses follow.
    std::string recipient; is >> recipient;
    if (recipient.empty()) {
        std::cout << "  unknown command. type 'help'.\n";
        return true;
    }
    std::vector<std::string> witnesses;
    for (std::string w; is >> w; ) witnesses.push_back(w);

    Event e = make_event(cmd, "player", recipient, witnesses);
    e.description = "the player " + cmd + "s " + recipient;
    const int n = sim.dispatch(e);
    if (n == 0) {
        std::cout << "  no such villager: " << recipient << "\n";
        return true;
    }
    std::cout << "  fired '" << cmd << "' at " << recipient
              << " (witnesses: " << witnesses.size() << ")\n";
    if (auto* v = sim.find(recipient)) { std::cout << "  recipient:"; print_brief(*v); }
    for (const auto& wn : witnesses) {
        if (auto* v = sim.find(wn)) { std::cout << "  witness:  "; print_brief(*v); }
    }
    return true;
}

}  // namespace

int main() {
    Simulation sim;
    // Same three villagers as the smoke test, with their authored backstories.
    sim.add_villager("Greta").wiring.reinforce("betrayal",  0.4f);
    sim.add_villager("Bram").wiring.reinforce("curiosity",  0.6f);
    sim.add_villager("Astrid").wiring.reinforce("ownership", 0.5f);

    std::cout << "Echo brain REPL.  three villagers loaded: Greta, Bram, Astrid.\n";
    std::cout << "type 'help' for commands.  type 'quit' to exit.\n\n";

    std::string line;
    while (true) {
        std::cout << "> ";
        std::cout.flush();
        if (!std::getline(std::cin, line)) break;
        if (!process(sim, line)) break;
    }
    return 0;
}
