#include "echo/brain.h"

namespace echo {

namespace {

bool is_routine(const std::string& kind) {
    return kind == "greet"
        || kind == "eat"
        || kind == "drink"
        || kind == "sleep"
        || kind == "work"
        || kind == "weather"
        || kind == "smalltalk";
}

}  // namespace

Interpretation CheapBrain::interpret(const Event& e, Villager& v) {
    Interpretation r{};
    if (!is_routine(e.kind)) {
        r.handled = false;
        r.note = "cheap-brain: unrecognized kind '" + e.kind + "', handing off";
        return r;
    }

    constexpr float kRoutineWeight = 0.5f;
    v.history.encode(e, kRoutineWeight);

    if (e.kind == "eat")        v.state.needs["food"]  = 0.0f;
    else if (e.kind == "drink") v.state.needs["water"] = 0.0f;
    else if (e.kind == "sleep") v.state.needs["sleep"] = 0.0f;

    r.handled = true;
    r.weight = kRoutineWeight;
    r.note = "cheap-brain: routine '" + e.kind + "' handled";
    return r;
}

}  // namespace echo
