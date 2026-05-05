#pragma once

#include <chrono>
#include <string>
#include <unordered_map>
#include <vector>

namespace echo {

using Timestamp = std::chrono::steady_clock::time_point;

struct Event {
    std::string kind;
    std::string actor;
    std::string recipient;
    std::string description;
    std::vector<std::string> witnesses;
    std::unordered_map<std::string, std::string> tags;
    Timestamp at;
};

}  // namespace echo
