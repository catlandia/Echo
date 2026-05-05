#pragma once

#include "echo/event.h"

#include <string>
#include <vector>

namespace echo {

struct MemoryTrace {
    Event event;
    float weight;
    Timestamp encoded_at;
    Timestamp last_recalled;
};

class MemoryStore {
public:
    void encode(const Event& e, float weight);
    void decay(float dt_seconds);
    std::vector<const MemoryTrace*> recall_about(const std::string& subject) const;
    const std::vector<MemoryTrace>& all() const { return traces_; }

private:
    std::vector<MemoryTrace> traces_;
};

}  // namespace echo
