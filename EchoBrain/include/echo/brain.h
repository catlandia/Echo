#pragma once

#include "echo/event.h"
#include "echo/villager.h"

#include <string>

namespace echo {

struct Interpretation {
    bool handled = false;
    float weight = 0.0f;
    std::string note;
};

class IBrain {
public:
    virtual ~IBrain() = default;
    virtual Interpretation interpret(const Event& e, Villager& v) = 0;
};

class CheapBrain : public IBrain {
public:
    Interpretation interpret(const Event& e, Villager& v) override;
};

class LocalDeepBrain : public IBrain {
public:
    Interpretation interpret(const Event& e, Villager& v) override;
};

}  // namespace echo
