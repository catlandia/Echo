#include "echo/villager.h"

#include <algorithm>

namespace echo {

float Wiring::pathway(const std::string& name) const {
    const auto it = pathways.find(name);
    return it == pathways.end() ? 0.0f : it->second;
}

void Wiring::reinforce(const std::string& name, float delta) {
    auto& w = pathways[name];
    w = std::clamp(w + delta, 0.0f, 1.0f);
}

}  // namespace echo
