#include "echo/memory.h"

#include <chrono>
#include <cmath>

namespace echo {

void MemoryStore::encode(const Event& e, float weight) {
    const auto now = std::chrono::steady_clock::now();
    traces_.push_back(MemoryTrace{e, weight, now, now});
}

void MemoryStore::decay(float dt_seconds) {
    constexpr float kHalfLifeSeconds = 600.0f;
    constexpr float kFormativeFloor  = 5.0f;
    const float k = std::log(2.0f) / kHalfLifeSeconds;
    for (auto& t : traces_) {
        if (t.weight > kFormativeFloor) continue;
        t.weight *= std::exp(-k * dt_seconds);
    }
}

std::vector<const MemoryTrace*> MemoryStore::recall_about(const std::string& subject) const {
    std::vector<const MemoryTrace*> out;
    for (const auto& t : traces_) {
        if (t.event.actor == subject || t.event.recipient == subject) {
            out.push_back(&t);
        }
    }
    return out;
}

}  // namespace echo
