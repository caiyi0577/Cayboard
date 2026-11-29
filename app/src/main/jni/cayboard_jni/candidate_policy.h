#pragma once
#include <string>
#include <vector>

namespace rime { class Context; }

namespace cayboard {
bool RefineOmission(rime::Context* context);
// Called under the engine lock, before any schema/session is created.
void InitializeCandidatePolicy(const std::string& user_dir);
bool HideCandidate(const std::string& text);
bool RestoreCandidate(const std::string& text);
// Texts hidden by the former long-press "delete"; kept only so they can be restored.
std::vector<std::string> HiddenCandidates();
}

extern "C" void rime_cayboard_candidate_policy_initialize(const char* user_data_dir);
