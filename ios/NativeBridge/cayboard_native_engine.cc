#include "CayboardNativeEngine.h"

#include <rime_api.h>
#include <rime/setup.h>

#include <candidate_pins.h>
#include <t9_digit_userdict.h>
#include <t9_processor.h>
#include <rime/dict/dictionary.h>
#include <rime/algo/syllabifier.h>
#include <rime/deployer.h>
#include <rime/engine.h>
#include <rime/module.h>
#include <rime/resource.h>
#include <rime/service.h>
#include <rime/schema.h>
#include <rime/ticket.h>
#include <rime/gear/grammar.h>
#include <rime/dict/user_dictionary.h>
#include <opencc/Config.hpp>
#include <opencc/ResourceProvider.hpp>
#include "candidate_policy.h"
#include "candidate_pins.h"

#include <algorithm>
#include <array>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <mutex>
#include <new>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace cayboard::pins { void Initialize(const std::string& user_dir); }
namespace cayboard { void InitializeCandidatePolicy(const std::string& user_dir); }

void rime_require_module_octagram();
void rime_require_module_core();
void rime_require_module_dict();
void rime_require_module_gears();
void rime_require_module_levers();
void rime_require_module_lua();
void rime_require_module_predict();
void rime_require_module_t9();
void rime_require_module_cayboard_candidate_policy();
extern "C" void rime_cayboard_candidate_policy_initialize(const char* user_data_dir);

void InitializeCandidatePolicyModule() {
    auto& deployer = rime::Service::instance().deployer();
    const auto userDirectory = deployer.user_data_dir.string();
    rime_cayboard_candidate_policy_initialize(userDirectory.c_str());
    rime_require_module_lua();
}

struct OwnedCandidate {
    std::string text;
    std::string comment;
    int32_t index = -1;
};

struct CayboardEngineHandle {
    RimeApi* api = nullptr;
    RimeSessionId session = 0;
    std::string userDirectory;
    std::string sharedDirectory;
    std::string schema;
    std::string input;
    std::string preedit;
    std::string committed;
    std::string learningDecoder;
    std::string learningInput;
    std::string learningText;
    std::string learningComment;
    std::string learningPinyin;
    std::string t9BaseContext;
    std::string t9OriginalInput;
    std::vector<std::string> t9PartialTexts;
    std::vector<std::string> t9PartialPinyins;
    std::vector<OwnedCandidate> candidates;
    std::vector<CayboardInputCandidate> candidateViews;
    std::vector<OwnedCandidate> browsedCandidates;
    std::vector<CayboardInputCandidate> browsedCandidateViews;
    std::vector<std::string> durableOrder;
    std::vector<const char*> durableOrderViews;
    std::vector<std::string> t9PinyinOptions;
    std::vector<const char*> t9PinyinOptionViews;
    std::vector<std::string> queriedDurableOrder;
    std::vector<const char*> queriedDurableOrderViews;
    uint64_t revision = 0;
    uint64_t nextRevision = 1;
    bool ascii = false;
    bool traditional = false;
    bool punctuationCommitsCandidate = true;
    bool physicalSuggestionsEnabled = true;
    bool hasNextPage = false;
    bool hasPreviousPage = false;
    bool hasNextCandidate = false;
    bool t9LeftPanelIdle = true;
    bool maintenanceMode = false;
    int highlightedCandidateIndex = 0;
    bool apiSetup = false;
    bool initialized = false;
    std::mutex mutex;
};

namespace {

constexpr const char* kVersion = "0.1.0";
constexpr const char* kT9Schema = "t9_pinyin";
std::mutex g_engineMutex;
bool g_engineActive = false;
std::string g_userId = "cayboard-ios";
std::string g_syncDirectory;

void SetError(char* output, size_t capacity, const std::string& message) {
    if (output && capacity) std::snprintf(output, capacity, "%s", message.c_str());
}

void RegisterCayboardModules() {
    // Pull static plugin translation units into the final archive so their
    // constructor registrations run before librime loads the named modules.
    rime_require_module_core();
    rime_require_module_dict();
    rime_require_module_gears();
    rime_require_module_levers();
    rime_require_module_lua();
    rime_require_module_octagram();
    rime_require_module_predict();
    rime_require_module_t9();
    rime_require_module_cayboard_candidate_policy();
}

void ConfigureSyncDirectory(const std::string& userDirectory) {
    rime::Service::instance().deployer().user_id = g_userId;
    const std::string syncDirectory = g_syncDirectory.empty()
        ? (std::filesystem::path(userDirectory).parent_path() / "sync").string()
        : g_syncDirectory;
    rime::Service::instance().deployer().sync_dir = std::filesystem::path(syncDirectory);
}

std::string CopyCString(const char* value) { return value ? value : ""; }

std::string BundleRevision(const std::string& sharedDirectory) {
    const auto revision = std::filesystem::path(sharedDirectory).parent_path().filename().string();
    if (revision.size() != 64 ||
        !std::all_of(revision.begin(), revision.end(), [](unsigned char ch) {
            return std::isxdigit(ch) != 0;
        })) {
        throw std::runtime_error("offline bundle directory does not have a valid revision");
    }
    return revision;
}

bool IsT9Schema(const std::string& schema) {
    constexpr const char* suffix = "_t9";
    return schema == kT9Schema ||
        schema == "cayboard_pinyin" ||
        (schema.size() > 4 && schema.compare(schema.size() - 3, 3, suffix) == 0);
}

std::string Join(const std::vector<std::string>& values, const char* separator) {
    std::string result;
    for (const auto& value : values) {
        if (!result.empty()) result += separator;
        result += value;
    }
    return result;
}

std::string T9PartialText(const CayboardEngineHandle* engine) {
    return engine ? Join(engine->t9PartialTexts, "") : "";
}

std::string T9PartialPinyin(const CayboardEngineHandle* engine) {
    return engine ? Join(engine->t9PartialPinyins, " ") : "";
}

void SetLeftContext(CayboardEngineHandle* engine, const char* text_before_cursor) {
    if (!engine || !engine->api || !engine->session) return;
    // The Cayboard T9 decoder distinguishes an explicitly supplied empty context
    // from an unknown context with the same record separator used by Android.
    const std::string value = std::string("\x1e") + CopyCString(text_before_cursor);
    engine->api->set_property(engine->session, "cayboard_left_context", value.c_str());
}

size_t Utf8Length(const std::string& text) {
    size_t count = 0;
    for (unsigned char byte : text) if ((byte & 0xc0) != 0x80) ++count;
    return count;
}

void AdvanceRevision(CayboardEngineHandle* engine) {
    engine->revision = engine->nextRevision++;
    if (engine->nextRevision == 0) engine->nextRevision = 1;
}

void ReadCommit(CayboardEngineHandle* engine) {
    RIME_STRUCT(RimeCommit, commit);
    if (engine->api->get_commit(engine->session, &commit)) {
        engine->committed = CopyCString(commit.text);
        engine->api->free_commit(&commit);
    }
}

struct PendingT9Choice {
    std::string input;
    std::string text;
    std::string pinyin;
};

PendingT9Choice CaptureT9Choice(CayboardEngineHandle* engine) {
    PendingT9Choice choice;
    if (!engine || !IsT9Schema(engine->schema) || engine->t9OriginalInput.empty() ||
        !engine->t9PartialTexts.empty()) return choice;
    choice.input = rime::T9DigitUserDict::BuildLookupKey(engine->t9OriginalInput);
    if (choice.input.empty()) return choice;
    RIME_STRUCT(RimeContext, context);
    if (!engine->api->get_context(engine->session, &context)) return choice;
    const int index = context.menu.highlighted_candidate_index;
    if (index >= 0 && index < context.menu.num_candidates) {
        choice.text = CopyCString(context.menu.candidates[index].text);
        choice.pinyin = CopyCString(context.menu.candidates[index].comment);
    }
    engine->api->free_context(&context);
    return choice;
}

void ProcessKey(CayboardEngineHandle* engine, int keycode) {
    const PendingT9Choice selected = CaptureT9Choice(engine);
    engine->api->process_key(engine->session, keycode, 0);
    if (engine->api->is_maintenance_mode && engine->api->is_maintenance_mode()) {
        engine->maintenanceMode = true;
        return;
    }
    if (auto* processor = rime::T9ProcessorRequire()) processor->FlushEngineInput();
    ReadCommit(engine);
    if (!selected.input.empty() && !selected.text.empty() &&
        selected.text == engine->committed && !selected.pinyin.empty()) {
        engine->learningDecoder = engine->schema;
        engine->learningInput = selected.input;
        engine->learningText = engine->committed;
        engine->learningComment = selected.pinyin;
        engine->learningPinyin = selected.pinyin;
    }
    if (!engine->committed.empty()) {
        engine->t9OriginalInput.clear();
        engine->t9PartialTexts.clear();
        engine->t9PartialPinyins.clear();
        engine->t9BaseContext.clear();
    }
}

void LearnT9Choice(CayboardEngineHandle* engine, const std::string& input,
                   const std::string& text, const std::string& pinyin) {
    if (input.empty() || text.empty() || pinyin.empty() ||
        !IsT9Schema(engine->schema) || !rime::T9DigitUserDict::Instance().loaded())
        return;
    rime::T9DigitUserDict::Instance().Memorize(input, text, pinyin);
    if (auto* processor = rime::T9ProcessorRequire())
        processor->MemorizeExternalCandidate(text, pinyin);
}

void SaveTraditionalPreference(const CayboardEngineHandle* engine, bool enabled) {
    const auto preference = std::filesystem::path(engine->userDirectory) / "cayboard_traditionalization.txt";
    const auto pending = preference.string() + ".tmp";
    {
        std::ofstream output(pending, std::ios::binary | std::ios::trunc);
        if (!output || !(output << (enabled ? "1\n" : "0\n")))
            throw std::runtime_error("could not save traditional output preference");
    }
    std::error_code ignored;
    std::filesystem::remove(preference, ignored);
    std::filesystem::rename(pending, preference);
}

bool ReadSnapshot(CayboardEngineHandle* engine) {
    engine->committed.clear();
    engine->input.clear();
    engine->preedit.clear();
    engine->candidates.clear();
    engine->durableOrder.clear();
    engine->hasNextPage = false;
    engine->hasPreviousPage = false;
    engine->hasNextCandidate = false;
    engine->ascii = false;
    engine->traditional = false;
    if (!engine->session) return false;
    if (engine->api->is_maintenance_mode && engine->api->is_maintenance_mode()) {
        engine->maintenanceMode = true;
        return false;
    }
    engine->maintenanceMode = false;

    ReadCommit(engine);
    engine->input = CopyCString(engine->api->get_input(engine->session));

    RIME_STRUCT(RimeContext, context);
    if (engine->api->get_context(engine->session, &context)) {
        engine->preedit = CopyCString(context.composition.preedit);
        engine->hasNextPage = !context.menu.is_last_page;
        engine->hasPreviousPage = context.menu.page_no > 0;
        engine->highlightedCandidateIndex = std::max(0, context.menu.highlighted_candidate_index);
        for (int i = 0; i < context.menu.num_candidates; ++i) {
            engine->candidates.push_back({CopyCString(context.menu.candidates[i].text),
                CopyCString(context.menu.candidates[i].comment), i});
        }
        engine->api->free_context(&context);
    }

    RIME_STRUCT(RimeStatus, status);
    if (engine->api->get_status(engine->session, &status)) {
        engine->ascii = status.is_ascii_mode != False;
        engine->schema = CopyCString(status.schema_id);
        engine->api->free_status(&status);
    }
    if (engine->schema.empty()) {
        std::array<char, 256> schema{};
        if (engine->api->get_current_schema(engine->session, schema.data(), schema.size()))
            engine->schema = schema.data();
    }

    engine->traditional = engine->api->get_option &&
        engine->api->get_option(engine->session, "traditionalization") != False;
    engine->hasNextCandidate = engine->highlightedCandidateIndex + 1 <
        static_cast<int>(engine->candidates.size()) || engine->hasNextPage;
    if (engine->physicalSuggestionsEnabled && engine->schema == kT9Schema && engine->t9PartialTexts.empty()) {
        const std::string lookupKey = rime::T9DigitUserDict::BuildLookupKey(engine->input);
        for (const auto& entry : rime::T9DigitUserDict::Instance().Lookup(lookupKey, 64)) {
            if (!entry.text.empty()) engine->durableOrder.push_back(entry.text);
        }
    }
    engine->t9PinyinOptions.clear();
    engine->t9LeftPanelIdle = true;
    if (engine->schema == kT9Schema) {
        if (auto* processor = rime::T9ProcessorRequire()) {
            rime::LeftPanelStateData panel;
            processor->GetLeftPanelState(panel);
            engine->t9LeftPanelIdle = panel.state == rime::LeftPanelStateData::State::kIdle;
            if (!panel.panel_digits.empty())
                processor->GetFirstSyllableOptions(panel.panel_digits, 20, engine->t9PinyinOptions);
        }
    }
    return true;
}

void Publish(CayboardEngineHandle* engine, CayboardInputUpdate* update) {
    if (!update) return;
    engine->candidateViews.clear();
    engine->candidateViews.reserve(engine->candidates.size());
    for (const auto& source : engine->candidates) {
        CayboardInputCandidate row{};
        row.text = source.text.c_str();
        row.comment = source.comment.c_str();
        row.selection_kind = CAYBOARD_SELECTION_ENGINE;
        row.candidate_index = source.index;
        row.revision = engine->revision;
        engine->candidateViews.push_back(row);
    }
    update->revision = engine->revision;
    update->decoder_id = engine->schema.c_str();
    update->input = engine->input.c_str();
    update->preedit = engine->preedit.c_str();
    update->committed_text = engine->committed.c_str();
    update->candidates = engine->candidateViews.empty() ? nullptr : engine->candidateViews.data();
    update->candidate_count = engine->candidateViews.size();
    update->has_next_candidate = engine->hasNextCandidate;
    update->has_previous_page = engine->hasPreviousPage;
    update->has_next_page = engine->hasNextPage;
    update->is_maintenance_mode = engine->maintenanceMode;
    update->is_ascii = engine->ascii;
    update->is_traditional = engine->traditional;
    update->has_candidate_learning_event = !engine->learningDecoder.empty() && !engine->learningInput.empty() &&
        !engine->learningText.empty();
    update->has_t9_learning_event = update->has_candidate_learning_event && !engine->learningPinyin.empty();
    engine->durableOrderViews.clear();
    engine->durableOrderViews.reserve(engine->durableOrder.size());
    for (const auto& value : engine->durableOrder) engine->durableOrderViews.push_back(value.c_str());
    update->candidate_order = engine->durableOrderViews.empty() ? nullptr : engine->durableOrderViews.data();
    update->candidate_order_count = engine->durableOrder.size();
    update->learning_decoder_id = engine->learningDecoder.c_str();
    update->learning_input = engine->learningInput.c_str();
    update->learning_text = engine->learningText.c_str();
    update->learning_comment = engine->learningComment.c_str();
    update->learning_pinyin = engine->learningPinyin.c_str();
    engine->t9PinyinOptionViews.clear();
    engine->t9PinyinOptionViews.reserve(engine->t9PinyinOptions.size());
    for (const auto& value : engine->t9PinyinOptions) engine->t9PinyinOptionViews.push_back(value.c_str());
    update->t9_pinyin_options = engine->t9PinyinOptionViews.empty() ? nullptr : engine->t9PinyinOptionViews.data();
    update->t9_pinyin_option_count = engine->t9PinyinOptionViews.size();
    update->t9_left_panel_idle = engine->t9LeftPanelIdle;
    update->is_partial_t9 = IsT9Schema(engine->schema) && !engine->t9PartialTexts.empty();
}

bool ConfigureRuntime(RimeApi* api, const std::string& userDirectory,
                      const std::string& sharedDirectory, const std::string& stagingDirectory,
                      RimeTraits* traits,
                      bool* setupComplete,
                      char* error, size_t capacity) {
    if (!api || !traits || !setupComplete || !api->setup || !api->initialize ||
        !api->deployer_initialize || !api->finalize) {
        SetError(error, capacity, "librime API is unavailable");
        return false;
    }
    static const char* modules[] = {"default", "deployer", "octagram", "lua", "predict", "t9",
                                    "cayboard_candidate_policy", nullptr};
    const std::string logDirectory = userDirectory + "/logs";
    const std::string prebuiltDirectory =
        (std::filesystem::path(sharedDirectory) / "build").string();
    std::filesystem::create_directories(userDirectory);
    std::filesystem::create_directories(logDirectory);
    std::filesystem::create_directories(stagingDirectory);
    RegisterCayboardModules();
    traits->shared_data_dir = sharedDirectory.c_str();
    traits->user_data_dir = userDirectory.c_str();
    traits->app_name = "cayboard.engine";
    traits->distribution_name = "Cayboard";
    traits->distribution_code_name = "cayboard";
    traits->distribution_version = kVersion;
    traits->log_dir = logDirectory.c_str();
    traits->staging_dir = stagingDirectory.c_str();
    traits->prebuilt_data_dir = prebuiltDirectory.c_str();
    traits->min_log_level = 1;
    traits->modules = modules;
    api->setup(traits);
    *setupComplete = true;
    api->deployer_initialize(traits);
    api->initialize(traits);
    ConfigureSyncDirectory(userDirectory);
    return true;
}

void ApplyPageSize(RimeApi* api, const std::string& schema, int pageSize) {
    if (!api || !api->schema_open || !api->config_set_int || !api->config_close || pageSize < 1) return;
    RimeConfig config{};
    if (!api->schema_open(schema.c_str(), &config)) return;
    api->config_set_int(&config, "menu/page_size", pageSize);
    api->config_close(&config);
}

void ReadUserLearning(CayboardEngineHandle* engine, const CayboardInputCommand* command) {
    engine->learningDecoder = CopyCString(command->learning_decoder_id);
    engine->learningInput = CopyCString(command->learning_input);
    engine->learningText = CopyCString(command->learning_text);
    engine->learningComment = CopyCString(command->learning_comment);
    engine->learningPinyin = CopyCString(command->learning_pinyin);
}

bool Refresh(CayboardEngineHandle* engine) {
    if (!ReadSnapshot(engine)) return false;
    AdvanceRevision(engine);
    for (auto& candidate : engine->candidates) candidate.index = candidate.index;
    return true;
}

bool SelectNext(CayboardEngineHandle* engine, bool forward) {
    if (engine->candidates.empty() || !engine->api->highlight_candidate_on_current_page) return false;
    int target = engine->highlightedCandidateIndex + (forward ? 1 : -1);
    if (target >= 0 && static_cast<size_t>(target) < engine->candidates.size())
        return engine->api->highlight_candidate_on_current_page(engine->session, static_cast<size_t>(target));
    if (target >= static_cast<int>(engine->candidates.size()) && engine->hasNextPage && engine->api->change_page) {
        if (!engine->api->change_page(engine->session, False)) return false;
        return engine->api->highlight_candidate_on_current_page(engine->session, 0);
    }
    if (target < 0 && engine->hasPreviousPage && engine->api->change_page) {
        if (!engine->api->change_page(engine->session, True)) return false;
        RIME_STRUCT(RimeContext, context);
        if (!engine->api->get_context(engine->session, &context)) return false;
        const int last = std::max(0, context.menu.num_candidates - 1);
        engine->api->free_context(&context);
        return engine->api->highlight_candidate_on_current_page(engine->session, static_cast<size_t>(last));
    }
    return false;
}

// A remembered candidate is not tied to a page index. Resolve it against the
// current full candidate list before committing so an old memory record cannot
// inject arbitrary text after the composition has changed.
bool FindCandidate(CayboardEngineHandle* engine, const std::string& text,
                   const std::string& comment, size_t* globalIndex) {
    if (!engine || !engine->api || !engine->session || !globalIndex ||
        !engine->api->candidate_list_from_index ||
        !engine->api->candidate_list_next || !engine->api->candidate_list_end)
        return false;
    RimeCandidateListIterator iterator{};
    if (!engine->api->candidate_list_from_index(engine->session, &iterator, 0)) return false;
    size_t index = 0;
    bool found = false;
    while (engine->api->candidate_list_next(&iterator)) {
        const std::string currentText = CopyCString(iterator.candidate.text);
        const std::string currentComment = CopyCString(iterator.candidate.comment);
        if (currentText == text && (comment.empty() || currentComment == comment)) {
            *globalIndex = index;
            found = true;
            break;
        }
        ++index;
    }
    engine->api->candidate_list_end(&iterator);
    return found;
}

int32_t ApplyCommand(CayboardEngineHandle* engine, const CayboardInputCommand* command,
                     CayboardInputUpdate* update, char* error, size_t capacity) {
    engine->committed.clear();
    engine->learningDecoder.clear();
    engine->learningInput.clear();
    engine->learningText.clear();
    engine->learningComment.clear();
    engine->learningPinyin.clear();
    if (IsT9Schema(engine->schema)) {
        if (!engine->input.empty() && command->command == CAYBOARD_COMMAND_INSERT) {
            const std::string left = engine->t9BaseContext + T9PartialText(engine);
            SetLeftContext(engine, left.c_str());
        }
    }
    AdvanceRevision(engine);
    switch (command->command) {
        case CAYBOARD_COMMAND_INSERT: {
            const std::string text = CopyCString(command->text);
            if (text.empty()) { SetError(error, capacity, "insert requires text"); return 0; }
            if (IsT9Schema(engine->schema) && engine->input.empty() &&
                engine->t9PartialTexts.empty()) {
                engine->t9BaseContext = CopyCString(command->text_before_cursor);
                engine->t9OriginalInput.clear();
                SetLeftContext(engine, engine->t9BaseContext.c_str());
            }
            for (unsigned char ch : text) {
                ProcessKey(engine, ch);
                if (IsT9Schema(engine->schema) && ch >= '2' && ch <= '9')
                    engine->t9OriginalInput.push_back(static_cast<char>(ch));
            }
            break;
        }
        case CAYBOARD_COMMAND_DELETE_BACKWARD:
            ProcessKey(engine, 0xff08);
            if (IsT9Schema(engine->schema) && !engine->t9OriginalInput.empty())
                engine->t9OriginalInput.pop_back();
            break;
        case CAYBOARD_COMMAND_NEXT_CANDIDATE:
            SelectNext(engine, true);
            break;
        case CAYBOARD_COMMAND_SELECT_CANDIDATE:
            SetError(error, capacity, "use cayboard_engine_commit to select a candidate");
            return 0;
        case CAYBOARD_COMMAND_COMMIT:
            engine->api->commit_composition(engine->session);
            ReadCommit(engine);
            engine->t9OriginalInput.clear();
            engine->t9PartialTexts.clear();
            engine->t9PartialPinyins.clear();
            engine->t9BaseContext.clear();
            break;
        case CAYBOARD_COMMAND_PREVIOUS_PAGE:
            if (engine->api->change_page) engine->api->change_page(engine->session, True);
            break;
        case CAYBOARD_COMMAND_NEXT_PAGE:
            if (engine->api->change_page) engine->api->change_page(engine->session, False);
            break;
        case CAYBOARD_COMMAND_CLEAR:
            if (auto* processor = rime::T9ProcessorRequire()) processor->ClearComposition(1);
            engine->api->clear_composition(engine->session);
            engine->t9OriginalInput.clear();
            engine->t9PartialTexts.clear();
            engine->t9PartialPinyins.clear();
            engine->t9BaseContext.clear();
            break;
        case CAYBOARD_COMMAND_TOGGLE_ASCII:
            engine->api->set_option(engine->session, "ascii_mode",
                engine->api->get_option(engine->session, "ascii_mode") ? False : True);
            if (IsT9Schema(engine->schema)) {
                engine->t9OriginalInput.clear();
                engine->t9PartialTexts.clear();
                engine->t9PartialPinyins.clear();
                engine->t9BaseContext.clear();
            }
            break;
        case CAYBOARD_COMMAND_SET_ASCII_MODE: {
            const bool enabled = CopyCString(command->text) == "1";
            engine->api->set_option(engine->session, "ascii_mode", enabled ? True : False);
            if (IsT9Schema(engine->schema)) {
                engine->t9OriginalInput.clear();
                engine->t9PartialTexts.clear();
                engine->t9PartialPinyins.clear();
                engine->t9BaseContext.clear();
            }
            break;
        }
        case CAYBOARD_COMMAND_SET_PAGE_SIZE: {
            const int pageSize = std::max(1, std::atoi(command->text ? command->text : "20"));
            ApplyPageSize(engine->api, engine->schema, pageSize);
            auto session = rime::Service::instance().GetSession(static_cast<rime::SessionId>(engine->session));
            if (session && session->schema() && session->schema()->page_size() != pageSize)
                session->ApplySchema(new rime::Schema(engine->schema));
            break;
        }
        case CAYBOARD_COMMAND_SET_TRADITIONAL_MODE: {
            engine->traditional = CopyCString(command->text) == "1";
            engine->api->set_option(engine->session, "traditionalization",
                engine->traditional ? True : False);
            SaveTraditionalPreference(engine, engine->traditional);
            break;
        }
        case CAYBOARD_COMMAND_SET_PUNCTUATION_CANDIDATE_COMMIT:
            engine->punctuationCommitsCandidate = CopyCString(command->text) == "1";
            break;
        case CAYBOARD_COMMAND_SET_PHYSICAL_SUGGESTIONS:
            engine->physicalSuggestionsEnabled = CopyCString(command->text) == "1";
            break;
        case CAYBOARD_COMMAND_TOGGLE_TRADITIONAL:
            engine->traditional = !engine->traditional;
            engine->api->set_option(engine->session, "traditionalization",
                engine->traditional ? True : False);
            SaveTraditionalPreference(engine, engine->traditional);
            break;
        case CAYBOARD_COMMAND_SELECT_SCHEMA: {
            const std::string schema = CopyCString(command->text);
            if (schema.empty() || !engine->api->select_schema(engine->session, schema.c_str())) {
                SetError(error, capacity, "Rime rejected schema selection");
                return 0;
            }
            engine->schema = schema;
            if (IsT9Schema(schema)) {
                engine->traditional = engine->api->get_option(engine->session, "traditionalization") != False;
                SaveTraditionalPreference(engine, engine->traditional);
            }
            break;
        }
        case CAYBOARD_COMMAND_TOGGLE_SYMBOLS:
            break;
        case CAYBOARD_COMMAND_REFRESH:
            break;
        case CAYBOARD_COMMAND_SPACE:
            ProcessKey(engine, ' ');
            break;
        case CAYBOARD_COMMAND_NEWLINE:
            ProcessKey(engine, 0xff0d);
            if (!engine->committed.empty()) engine->committed.push_back('\n');
            break;
        case CAYBOARD_COMMAND_LEARN_CANDIDATE:
            ReadUserLearning(engine, command);
            if (!engine->learningPinyin.empty()) {
                if (!IsT9Schema(engine->schema) ||
                    !rime::T9DigitUserDict::Instance().loaded()) {
                    SetError(error, capacity, "T9 user dictionary is unavailable");
                    return 0;
                }
                LearnT9Choice(engine,
                    rime::T9DigitUserDict::BuildLookupKey(engine->learningInput),
                    engine->learningText, engine->learningPinyin);
            }
            break;
    }
    const std::string committed = engine->committed;
    const std::string learningDecoder = engine->learningDecoder;
    const std::string learningInput = engine->learningInput;
    const std::string learningText = engine->learningText;
    const std::string learningComment = engine->learningComment;
    const std::string learningPinyin = engine->learningPinyin;
    if (!ReadSnapshot(engine)) { SetError(error, capacity, "Rime session was lost"); return 0; }
    engine->committed = committed;
    engine->learningDecoder = learningDecoder;
    engine->learningInput = learningInput;
    engine->learningText = learningText;
    engine->learningComment = learningComment;
    engine->learningPinyin = learningPinyin;
    Publish(engine, update);
    return 1;
}

}  // namespace

void rime_require_module_cayboard_candidate_policy() {
    static RimeModule module{};
    if (module.data_size == 0) {
        RIME_STRUCT_INIT(RimeModule, module);
        module.module_name = "cayboard_candidate_policy";
        module.initialize = &InitializeCandidatePolicyModule;
        module.finalize = nullptr;
    }
    RimeRegisterModule(&module);
}

extern "C" {

void cayboard_engine_set_user_id(const char* user_id, const char* sync_directory) {
    std::lock_guard<std::mutex> global(g_engineMutex);
    if (g_engineActive) return;
    if (user_id && *user_id) g_userId = user_id;
    if (sync_directory && *sync_directory) g_syncDirectory = sync_directory;
}

CayboardEngineHandle* cayboard_engine_create(const char* user_data_dir, const char* shared_data_dir,
                                             char* error_buffer, size_t error_buffer_size) {
    if (!user_data_dir || !shared_data_dir || !*user_data_dir || !*shared_data_dir) {
        SetError(error_buffer, error_buffer_size, "user and shared data directories are required");
        return nullptr;
    }
    std::lock_guard<std::mutex> global(g_engineMutex);
    if (g_engineActive) { SetError(error_buffer, error_buffer_size, "librime has one process-global session"); return nullptr; }
    auto* engine = new (std::nothrow) CayboardEngineHandle;
    if (!engine) { SetError(error_buffer, error_buffer_size, "out of memory"); return nullptr; }
    try {
        engine->userDirectory = user_data_dir;
        engine->sharedDirectory = shared_data_dir;
        const std::string revision = BundleRevision(engine->sharedDirectory);
        const auto schemaPath = std::filesystem::path(engine->sharedDirectory) / "t9_pinyin.schema.yaml";
        const auto dictionaryPath = std::filesystem::path(engine->sharedDirectory) / "cayboard_pinyin.dict.yaml";
        if (!std::filesystem::is_regular_file(schemaPath))
            throw std::runtime_error("Missing offline nine-key schema: " + schemaPath.string());
        if (!std::filesystem::is_regular_file(dictionaryPath))
            throw std::runtime_error("Missing offline Chinese dictionary: " + dictionaryPath.string());
        std::filesystem::create_directories(engine->userDirectory);
        std::filesystem::create_directories(engine->userDirectory + "/logs");
        engine->api = rime_get_api();
        if (!engine->api) throw std::runtime_error("librime API is unavailable");
        static const char* modules[] = {"default", "octagram", "lua", "predict", "t9",
                                        "cayboard_candidate_policy", nullptr};
        const std::string stagingDirectory =
            (std::filesystem::path(engine->userDirectory) / "builds" / revision).string();
        RIME_STRUCT(RimeTraits, traits);
        traits.data_size = sizeof(traits) - sizeof(traits.data_size);
        traits.shared_data_dir = engine->sharedDirectory.c_str();
        traits.user_data_dir = engine->userDirectory.c_str();
        traits.app_name = "cayboard.engine";
        traits.distribution_name = "Cayboard";
        traits.distribution_code_name = "cayboard";
        traits.distribution_version = kVersion;
        traits.staging_dir = stagingDirectory.c_str();
        const std::string prebuiltDirectory =
            (std::filesystem::path(engine->sharedDirectory) / "build").string();
        traits.prebuilt_data_dir = prebuiltDirectory.c_str();
        traits.modules = modules;
        RegisterCayboardModules();
        const auto build = std::filesystem::path(stagingDirectory);
        if (!std::filesystem::is_regular_file(build / "t9_pinyin.prism.bin") ||
            !std::filesystem::is_regular_file(build / "cayboard_pinyin.table.bin") ||
            !std::filesystem::is_regular_file(build / "cayboard_t9_english.prism.bin") ||
            !std::filesystem::is_regular_file(build / "cayboard_t9_english.table.bin")) {
            throw std::runtime_error("Offline dictionaries are not prepared. Open the Cayboard host app first.");
        }
        if (!ConfigureRuntime(engine->api, engine->userDirectory, engine->sharedDirectory,
                              stagingDirectory, &traits, &engine->apiSetup,
                              error_buffer, error_buffer_size))
            throw std::runtime_error("unable to initialize librime runtime");
        engine->initialized = true;
        if (engine->api->is_maintenance_mode && engine->api->is_maintenance_mode())
            throw std::runtime_error("librime is still deploying offline dictionaries");
        const auto digitUserDictPath = (std::filesystem::path(engine->userDirectory) /
            "digit-dictionaries" / (revision + ".userdb")).string();
        if (!rime::T9DigitUserDict::ChangeFilePath(digitUserDictPath))
            throw std::runtime_error("could not open this version's T9 learning dictionary");
        engine->session = engine->api->create_session();
        if (!engine->session) throw std::runtime_error("unable to create Rime session");
        if (!engine->api->select_schema(engine->session, kT9Schema))
            throw std::runtime_error("Cayboard Chinese nine-key schema is unavailable");
        {
            std::ifstream preference(std::filesystem::path(engine->userDirectory) / "cayboard_traditionalization.txt");
            int enabled = 0;
            if (preference >> enabled)
                engine->api->set_option(engine->session, "traditionalization", enabled ? True : False);
        }
        AdvanceRevision(engine);
        ReadSnapshot(engine);
        g_engineActive = true;
        return engine;
    } catch (const std::exception& exception) {
        SetError(error_buffer, error_buffer_size, exception.what());
        if (engine->api && engine->apiSetup) {
            if (engine->session) engine->api->destroy_session(engine->session);
            engine->api->finalize();
            engine->apiSetup = false;
            engine->initialized = false;
        }
        rime::T9DigitUserDict::ReleaseDb();
        engine->session = 0;
        engine->api = nullptr;
        delete engine;
        return nullptr;
    } catch (...) {
        SetError(error_buffer, error_buffer_size, "unknown native engine initialization error");
        if (engine->api && engine->apiSetup) {
            if (engine->session) engine->api->destroy_session(engine->session);
            engine->api->finalize();
            engine->apiSetup = false;
            engine->initialized = false;
        }
        rime::T9DigitUserDict::ReleaseDb();
        engine->session = 0;
        engine->api = nullptr;
        delete engine;
        return nullptr;
    }
}

int32_t cayboard_engine_apply(CayboardEngineHandle* engine, const CayboardInputCommand* command,
                              CayboardInputUpdate* update, char* error_buffer, size_t error_buffer_size) {
    if (error_buffer && error_buffer_size) error_buffer[0] = '\0';
    if (!engine || !command || !update || !engine->initialized) {
        SetError(error_buffer, error_buffer_size, "invalid engine, command or output");
        return 0;
    }
    std::lock_guard<std::mutex> lock(engine->mutex);
    std::memset(update, 0, sizeof(*update));
    return ApplyCommand(engine, command, update, error_buffer, error_buffer_size);
}

void cayboard_engine_set_ascii_mode(CayboardEngineHandle* engine, int32_t enabled) {
    if (!engine || !engine->initialized || !engine->api->set_option) return;
    std::lock_guard<std::mutex> lock(engine->mutex);
    engine->api->set_option(engine->session, "ascii_mode", enabled ? True : False);
    ReadSnapshot(engine);
    AdvanceRevision(engine);
}

void cayboard_engine_set_physical_suggestions(CayboardEngineHandle* engine, int32_t enabled) {
    if (!engine || !engine->initialized) return;
    std::lock_guard<std::mutex> lock(engine->mutex);
    engine->physicalSuggestionsEnabled = enabled != 0;
    ReadSnapshot(engine);
    AdvanceRevision(engine);
}

void cayboard_engine_set_punctuation_candidate_commit(CayboardEngineHandle* engine, int32_t enabled) {
    if (!engine || !engine->initialized) return;
    std::lock_guard<std::mutex> lock(engine->mutex);
    engine->punctuationCommitsCandidate = enabled != 0;
    ReadSnapshot(engine);
    AdvanceRevision(engine);
}

void cayboard_engine_set_traditional_mode(CayboardEngineHandle* engine, int32_t enabled) {
    if (!engine || !engine->initialized || !engine->api->set_option) return;
    std::lock_guard<std::mutex> lock(engine->mutex);
    engine->api->set_option(engine->session, "traditionalization", enabled ? True : False);
    engine->traditional = enabled != 0;
    SaveTraditionalPreference(engine, engine->traditional);
    ReadSnapshot(engine);
    AdvanceRevision(engine);
}

int32_t cayboard_engine_apply_utf8(CayboardEngineHandle* engine, CayboardCommand command,
                                   const char* text, const char* text_before_cursor,
                                   char* error_buffer, size_t error_buffer_size) {
    CayboardInputCommand input{};
    input.command = command;
    input.text = text;
    input.text_before_cursor = text_before_cursor;
    CayboardInputUpdate update{};
    const int32_t result = cayboard_engine_apply(engine, &input, &update, error_buffer, error_buffer_size);
    return result;
}

int32_t cayboard_engine_select_schema_utf8(CayboardEngineHandle* engine, const char* schema,
                                            char* error_buffer, size_t error_buffer_size) {
    if (!schema || !*schema) {
        SetError(error_buffer, error_buffer_size, "schema id is required");
        return 0;
    }
    CayboardInputCommand command{};
    command.command = CAYBOARD_COMMAND_SELECT_SCHEMA;
    command.text = schema;
    CayboardInputUpdate update{};
    return cayboard_engine_apply(engine, &command, &update, error_buffer, error_buffer_size);
}

int32_t cayboard_engine_get_durable_candidate_order_utf8(
    CayboardEngineHandle* engine, const char* input,
    const char* const** candidates, size_t* candidate_count,
    char* error_buffer, size_t error_buffer_size) {
    if (error_buffer && error_buffer_size) error_buffer[0] = '\0';
    if (!engine || !input || !candidates || !candidate_count || !engine->initialized) {
        SetError(error_buffer, error_buffer_size, "invalid engine or candidate-order output");
        return 0;
    }
    std::lock_guard<std::mutex> lock(engine->mutex);
    engine->queriedDurableOrder.clear();
    engine->queriedDurableOrderViews.clear();
    const std::string key = rime::T9DigitUserDict::BuildLookupKey(input);
    for (const auto& entry : rime::T9DigitUserDict::Instance().Lookup(key, 64))
        if (!entry.text.empty()) engine->queriedDurableOrder.push_back(entry.text);
    engine->queriedDurableOrderViews.reserve(engine->queriedDurableOrder.size());
    for (const auto& text : engine->queriedDurableOrder)
        engine->queriedDurableOrderViews.push_back(text.c_str());
    *candidates = engine->queriedDurableOrderViews.empty()
        ? nullptr : engine->queriedDurableOrderViews.data();
    *candidate_count = engine->queriedDurableOrderViews.size();
    return 1;
}

int32_t cayboard_engine_learn_candidate_utf8(CayboardEngineHandle* engine, const char* decoder_id,
                                             const char* input_text, const char* text_value,
                                             const char* comment_value, const char* t9_pinyin,
                                             char* error_buffer, size_t error_buffer_size) {
    CayboardInputCommand command{};
    command.command = CAYBOARD_COMMAND_LEARN_CANDIDATE;
    command.learning_decoder_id = decoder_id;
    command.learning_input = input_text;
    command.learning_text = text_value;
    command.learning_comment = comment_value;
    command.learning_pinyin = t9_pinyin;
    CayboardInputUpdate update{};
    return cayboard_engine_apply(engine, &command, &update, error_buffer, error_buffer_size);
}

int32_t cayboard_engine_commit(CayboardEngineHandle* engine, const CayboardInputCandidate* candidate,
                              const char* text_before_cursor, CayboardInputUpdate* update,
                              char* error_buffer, size_t error_buffer_size) {
    if (error_buffer && error_buffer_size) error_buffer[0] = '\0';
    if (!engine || !candidate || !update || !engine->initialized) {
        SetError(error_buffer, error_buffer_size, "invalid engine, candidate or output");
        return 0;
    }
    std::lock_guard<std::mutex> lock(engine->mutex);
    std::memset(update, 0, sizeof(*update));
    const bool remembered = candidate->selection_kind == CAYBOARD_SELECTION_REMEMBERED;
    OwnedCandidate resolved;
    size_t rememberedGlobalIndex = 0;
    if (remembered) {
        resolved.text = CopyCString(candidate->text);
        resolved.comment = CopyCString(candidate->comment);
        bool rememberedT9 = false;
        if (IsT9Schema(engine->schema) && !resolved.comment.empty() && !engine->t9OriginalInput.empty()) {
            const auto key = rime::T9DigitUserDict::BuildLookupKey(engine->t9OriginalInput);
            const auto learned = rime::T9DigitUserDict::Instance().Lookup(key, 64);
            rememberedT9 = std::any_of(learned.begin(), learned.end(), [&](const auto& entry) {
                return entry.text == resolved.text && entry.pinyin == resolved.comment;
            });
        }
        if (candidate->revision != engine->revision || resolved.text.empty() ||
            (!rememberedT9 && !FindCandidate(engine, resolved.text, resolved.comment,
                                              &rememberedGlobalIndex))) {
            SetError(error_buffer, error_buffer_size, "remembered candidate is no longer available");
            return 0;
        }
    } else {
        if (candidate->revision != engine->revision || candidate->candidate_index < 0 ||
            static_cast<size_t>(candidate->candidate_index) >= engine->candidates.size()) {
            SetError(error_buffer, error_buffer_size, "candidate snapshot is stale");
            return 0;
        }
        const auto& current = engine->candidates[static_cast<size_t>(candidate->candidate_index)];
        // Engine selections carry a revision and page index. Swift does not
        // need to duplicate the display strings for this identity check; when
        // strings are supplied (for example by an Objective-C caller), verify
        // them as an additional guard.
        if ((candidate->text && current.text != CopyCString(candidate->text)) ||
            (candidate->comment && current.comment != CopyCString(candidate->comment))) {
            SetError(error_buffer, error_buffer_size, "candidate identity does not match current engine state");
            return 0;
        }
        resolved = current;
    }
    const std::string input = engine->input;
    const std::string text = resolved.text;
    const std::string comment = resolved.comment;
    const bool t9 = IsT9Schema(engine->schema) && !comment.empty();
    const std::string originalT9Input = engine->t9OriginalInput;
    AdvanceRevision(engine);
    engine->committed.clear();
    engine->learningDecoder.clear();
    engine->learningInput.clear();
    engine->learningText.clear();
    engine->learningComment.clear();
    engine->learningPinyin.clear();

    if (remembered && !t9) {
        engine->committed = resolved.text;
        engine->learningDecoder = engine->schema;
        engine->learningInput = input;
        engine->learningText = resolved.text;
        engine->learningComment = resolved.comment;
        if (!ReadSnapshot(engine)) {
            SetError(error_buffer, error_buffer_size, "Rime session was lost");
            return 0;
        }
        engine->committed = resolved.text;
        Publish(engine, update);
        return 1;
    }

    if (t9) {
        auto* processor = rime::T9ProcessorRequire();
        if (!processor) { SetError(error_buffer, error_buffer_size, "T9 processor is unavailable"); return 0; }
        if (remembered) {
            const std::string partialText = T9PartialText(engine);
            const std::string committed = partialText + text;
            const std::string pinyin = Join(engine->t9PartialPinyins, " ") +
                (engine->t9PartialPinyins.empty() ? "" : " ") + comment;
            processor->ClearComposition(1);
            engine->api->clear_composition(engine->session);
            engine->committed = committed;
            engine->learningDecoder = engine->schema;
            engine->learningInput = rime::T9DigitUserDict::BuildLookupKey(originalT9Input);
            engine->learningText = committed;
            engine->learningComment = pinyin;
            engine->learningPinyin = pinyin;
            if (!ReadSnapshot(engine)) {
                SetError(error_buffer, error_buffer_size, "Rime session was lost");
                return 0;
            }
            engine->committed = committed;
            engine->t9OriginalInput.clear();
            engine->t9PartialTexts.clear();
            engine->t9PartialPinyins.clear();
            engine->t9BaseContext.clear();
            Publish(engine, update);
            return 1;
        }
        const std::string partialText = T9PartialText(engine);
        const std::string leftContext = engine->t9BaseContext + partialText;
        SetLeftContext(engine, leftContext.c_str());
        const bool complete = processor->SelectCandidate(comment, text, static_cast<int>(Utf8Length(text)));
        processor->FlushEngineInput();
        if (!complete) {
            engine->t9PartialTexts.push_back(text);
            engine->t9PartialPinyins.push_back(comment);
            const std::string nextContext = engine->t9BaseContext + T9PartialText(engine);
            SetLeftContext(engine, nextContext.c_str());
            if (!ReadSnapshot(engine)) { SetError(error_buffer, error_buffer_size, "Rime session was lost"); return 0; }
            Publish(engine, update);
            return 2;
        }
        engine->api->clear_composition(engine->session);
        std::vector<std::string> learningTexts = engine->t9PartialTexts;
        std::vector<std::string> learningPinyins = engine->t9PartialPinyins;
        learningTexts.push_back(text);
        learningPinyins.push_back(comment);
        const std::string committed = Join(learningTexts, "");
        const std::string fullPinyin = Join(learningPinyins, " ");
        engine->committed = committed;
        engine->learningDecoder = engine->schema;
        engine->learningInput = rime::T9DigitUserDict::BuildLookupKey(originalT9Input);
        engine->learningText = committed;
        engine->learningComment = fullPinyin;
        engine->learningPinyin = fullPinyin;
        if (!ReadSnapshot(engine)) { SetError(error_buffer, error_buffer_size, "Rime session was lost"); return 0; }
        engine->committed = committed;
        engine->t9OriginalInput.clear();
        engine->t9PartialTexts.clear();
        engine->t9PartialPinyins.clear();
        engine->t9BaseContext.clear();
        Publish(engine, update);
        return 1;
    }

    const bool selected = remembered
        ? engine->api->select_candidate(engine->session, rememberedGlobalIndex)
        : engine->api->select_candidate_on_current_page(engine->session,
            static_cast<size_t>(candidate->candidate_index));
    if (!selected) {
        SetError(error_buffer, error_buffer_size, "Rime rejected candidate selection");
        return 0;
    }
    engine->api->commit_composition(engine->session);
    ReadCommit(engine);
    const std::string committed = engine->committed;
    if (committed.empty()) {
        ReadSnapshot(engine);
        Publish(engine, update);
        return 2;
    }
    engine->learningDecoder = engine->schema;
    engine->learningInput = input;
    engine->learningText = committed;
    engine->learningComment = comment;
    ReadSnapshot(engine);
    engine->committed = committed;
    Publish(engine, update);
    return 1;
}

int32_t cayboard_engine_commit_utf8(CayboardEngineHandle* engine,
                                    CayboardSelectionKind selection_kind,
                                    uint64_t revision,
                                    int32_t candidate_index,
                                    const char* candidate_text,
                                    const char* candidate_comment,
                                    const char* text_before_cursor,
                                    char* error_buffer,
                                    size_t error_buffer_size) {
    CayboardInputCandidate candidate{};
    candidate.selection_kind = selection_kind;
    candidate.revision = revision;
    candidate.candidate_index = candidate_index;
    candidate.text = candidate_text;
    candidate.comment = candidate_comment;
    CayboardInputUpdate update{};
    return cayboard_engine_commit(engine, &candidate, text_before_cursor, &update,
                                  error_buffer, error_buffer_size);
}

int32_t cayboard_engine_snapshot(CayboardEngineHandle* engine, CayboardInputUpdate* update,
                                 char* error_buffer, size_t error_buffer_size) {
    if (error_buffer && error_buffer_size) error_buffer[0] = '\0';
    if (!engine || !update || !engine->initialized) {
        SetError(error_buffer, error_buffer_size, "invalid engine or snapshot output");
        return 0;
    }
    std::lock_guard<std::mutex> lock(engine->mutex);
    std::memset(update, 0, sizeof(*update));
    Publish(engine, update);
    return 1;
}

void cayboard_engine_acknowledge_commit(CayboardEngineHandle* engine) {
    if (!engine || !engine->initialized) return;
    std::lock_guard<std::mutex> lock(engine->mutex);
    engine->committed.clear();
    engine->learningDecoder.clear();
    engine->learningInput.clear();
    engine->learningText.clear();
    engine->learningComment.clear();
    engine->learningPinyin.clear();
}

int32_t cayboard_engine_read_candidates(CayboardEngineHandle* engine, size_t from_index, size_t count,
                                       const CayboardInputCandidate** candidates, size_t* candidate_count,
                                       char* error_buffer, size_t error_buffer_size) {
    if (error_buffer && error_buffer_size) error_buffer[0] = '\0';
    if (!engine || !candidates || !candidate_count || !engine->initialized || count == 0 || count > 512 ||
        !engine->api->candidate_list_from_index || !engine->api->candidate_list_next ||
        !engine->api->candidate_list_end) {
        SetError(error_buffer, error_buffer_size, "invalid read-only candidate request");
        return 0;
    }
    std::lock_guard<std::mutex> lock(engine->mutex);
    engine->browsedCandidates.clear();
    engine->browsedCandidateViews.clear();
    RimeCandidateListIterator iterator{};
    if (!engine->api->candidate_list_from_index(engine->session, &iterator, from_index)) {
        SetError(error_buffer, error_buffer_size, "candidate list is unavailable");
        return 0;
    }
    while (engine->browsedCandidates.size() < count && engine->api->candidate_list_next(&iterator)) {
        const auto& item = iterator.candidate;
        engine->browsedCandidates.push_back({CopyCString(item.text), CopyCString(item.comment),
            static_cast<int32_t>(from_index + engine->browsedCandidates.size())});
    }
    engine->api->candidate_list_end(&iterator);
    engine->browsedCandidateViews.reserve(engine->browsedCandidates.size());
    for (const auto& item : engine->browsedCandidates) {
        CayboardInputCandidate row{};
        row.text = item.text.c_str();
        row.comment = item.comment.c_str();
        row.selection_kind = CAYBOARD_SELECTION_ENGINE;
        row.candidate_index = item.index;
        row.revision = engine->revision;
        engine->browsedCandidateViews.push_back(row);
    }
    *candidates = engine->browsedCandidateViews.empty() ? nullptr : engine->browsedCandidateViews.data();
    *candidate_count = engine->browsedCandidateViews.size();
    return 1;
}

int32_t cayboard_engine_select_t9_pinyin_utf8(CayboardEngineHandle* engine, uint64_t revision,
                                               int32_t option_index, CayboardInputUpdate* update,
                                               char* error_buffer, size_t error_buffer_size) {
    if (error_buffer && error_buffer_size) error_buffer[0] = '\0';
    if (!engine || !update || !engine->initialized || option_index < 0) {
        SetError(error_buffer, error_buffer_size, "invalid T9 pinyin selection");
        return 0;
    }
    std::lock_guard<std::mutex> lock(engine->mutex);
    std::memset(update, 0, sizeof(*update));
    if (revision != engine->revision || !IsT9Schema(engine->schema) ||
        static_cast<size_t>(option_index) >= engine->t9PinyinOptions.size()) {
        SetError(error_buffer, error_buffer_size, "T9 pinyin selection is stale");
        return 0;
    }
    const auto& encoded = engine->t9PinyinOptions[static_cast<size_t>(option_index)];
    const auto separator = encoded.rfind('|');
    if (separator == std::string::npos || separator == 0) {
        SetError(error_buffer, error_buffer_size, "invalid T9 pinyin option");
        return 0;
    }
    int digitLength = 0;
    try { digitLength = std::stoi(encoded.substr(separator + 1)); }
    catch (...) { SetError(error_buffer, error_buffer_size, "invalid T9 pinyin length"); return 0; }
    auto* processor = rime::T9ProcessorRequire();
    if (!processor || digitLength <= 0) {
        SetError(error_buffer, error_buffer_size, "T9 pinyin processor is unavailable");
        return 0;
    }
    processor->SelectPinyinDirect(encoded.substr(0, separator), digitLength);
    processor->FlushEngineInput();
    AdvanceRevision(engine);
    if (!ReadSnapshot(engine)) {
        SetError(error_buffer, error_buffer_size, "Rime session was lost after pinyin selection");
        return 0;
    }
    Publish(engine, update);
    return 1;
}

uint64_t cayboard_engine_revision(const CayboardEngineHandle* engine) { return engine ? engine->revision : 0; }
const char* cayboard_engine_decoder_id(const CayboardEngineHandle* engine) { return engine ? engine->schema.c_str() : ""; }
const char* cayboard_engine_input(const CayboardEngineHandle* engine) { return engine ? engine->input.c_str() : ""; }
const char* cayboard_engine_preedit(const CayboardEngineHandle* engine) { return engine ? engine->preedit.c_str() : ""; }
const char* cayboard_engine_committed_text(const CayboardEngineHandle* engine) { return engine ? engine->committed.c_str() : ""; }
size_t cayboard_engine_candidate_count(const CayboardEngineHandle* engine) {
    return engine ? engine->candidateViews.size() : 0;
}
const char* cayboard_engine_candidate_text(const CayboardEngineHandle* engine, size_t index) {
    return engine && index < engine->candidateViews.size() ? engine->candidateViews[index].text : "";
}
const char* cayboard_engine_candidate_comment(const CayboardEngineHandle* engine, size_t index) {
    return engine && index < engine->candidateViews.size() ? engine->candidateViews[index].comment : "";
}
int32_t cayboard_engine_candidate_kind(const CayboardEngineHandle* engine, size_t index) {
    return engine && index < engine->candidateViews.size() ? engine->candidateViews[index].selection_kind : -1;
}
int32_t cayboard_engine_candidate_index(const CayboardEngineHandle* engine, size_t index) {
    return engine && index < engine->candidateViews.size() ? engine->candidateViews[index].candidate_index : -1;
}
uint64_t cayboard_engine_candidate_revision(const CayboardEngineHandle* engine, size_t index) {
    return engine && index < engine->candidateViews.size() ? engine->candidateViews[index].revision : 0;
}
size_t cayboard_engine_candidate_order_count(const CayboardEngineHandle* engine) {
    return engine ? engine->durableOrderViews.size() : 0;
}
const char* cayboard_engine_candidate_order_at(const CayboardEngineHandle* engine, size_t index) {
    return engine && index < engine->durableOrderViews.size() ? engine->durableOrderViews[index] : "";
}
int32_t cayboard_engine_has_next_candidate(const CayboardEngineHandle* engine) { return engine && engine->hasNextCandidate; }
int32_t cayboard_engine_has_previous_page(const CayboardEngineHandle* engine) { return engine && engine->hasPreviousPage; }
int32_t cayboard_engine_has_next_page(const CayboardEngineHandle* engine) { return engine && engine->hasNextPage; }
int32_t cayboard_engine_is_ascii(const CayboardEngineHandle* engine) { return engine && engine->ascii; }
int32_t cayboard_engine_is_traditional(const CayboardEngineHandle* engine) { return engine && engine->traditional; }
int32_t cayboard_engine_is_partial_t9(const CayboardEngineHandle* engine) {
    return engine && IsT9Schema(engine->schema) && !engine->t9PartialTexts.empty();
}
int32_t cayboard_engine_is_maintenance_mode(const CayboardEngineHandle* engine) {
    return engine && engine->maintenanceMode;
}
int32_t cayboard_engine_get_user_id(char* buffer, size_t buffer_size) {
    if (!buffer || buffer_size == 0 || g_userId.empty()) return 0;
    SetError(buffer, buffer_size, g_userId);
    return 1;
}
int32_t cayboard_engine_has_candidate_learning(const CayboardEngineHandle* engine) {
    return engine && !engine->learningDecoder.empty() && !engine->learningInput.empty() && !engine->learningText.empty();
}
int32_t cayboard_engine_has_t9_learning(const CayboardEngineHandle* engine) {
    return cayboard_engine_has_candidate_learning(engine) && !engine->learningPinyin.empty();
}
const char* cayboard_engine_learning_decoder_id(const CayboardEngineHandle* engine) {
    return engine ? engine->learningDecoder.c_str() : "";
}
const char* cayboard_engine_learning_input(const CayboardEngineHandle* engine) {
    return engine ? engine->learningInput.c_str() : "";
}
const char* cayboard_engine_learning_text(const CayboardEngineHandle* engine) {
    return engine ? engine->learningText.c_str() : "";
}
const char* cayboard_engine_learning_comment(const CayboardEngineHandle* engine) {
    return engine ? engine->learningComment.c_str() : "";
}
const char* cayboard_engine_learning_pinyin(const CayboardEngineHandle* engine) {
    return engine ? engine->learningPinyin.c_str() : "";
}

void cayboard_engine_destroy(CayboardEngineHandle* engine) {
    if (!engine) return;
    std::lock_guard<std::mutex> global(g_engineMutex);
    std::lock_guard<std::mutex> lock(engine->mutex);
    if (engine->api && engine->initialized) {
        rime::T9DigitUserDict::CompactDb();
        if (engine->session) engine->api->destroy_session(engine->session);
        engine->api->finalize();
    }
    engine->apiSetup = false;
    rime::T9DigitUserDict::ReleaseDb();
    engine->initialized = false;
    g_engineActive = false;
    delete engine;
}

const char* cayboard_engine_version(void) { return kVersion; }

int32_t cayboard_engine_prepare(const char* user_data_dir, const char* shared_data_dir,
                                char* error_buffer, size_t error_buffer_size) {
    if (error_buffer && error_buffer_size) error_buffer[0] = '\0';
    if (!user_data_dir || !shared_data_dir || !*user_data_dir || !*shared_data_dir) {
        SetError(error_buffer, error_buffer_size, "user and shared data directories are required");
        return 0;
    }
    std::lock_guard<std::mutex> global(g_engineMutex);
    if (g_engineActive) {
        SetError(error_buffer, error_buffer_size, "native engine is active; prepare data before creating a session");
        return 0;
    }
    const std::string userDirectory(user_data_dir);
    const std::string sharedDirectory(shared_data_dir);
    std::string revision;
    try {
        revision = BundleRevision(sharedDirectory);
    } catch (const std::exception& exception) {
        SetError(error_buffer, error_buffer_size, exception.what());
        return 0;
    }
    const auto schemaPath = std::filesystem::path(sharedDirectory) / "t9_pinyin.schema.yaml";
    const auto dictionaryPath = std::filesystem::path(sharedDirectory) / "cayboard_pinyin.dict.yaml";
    if (!std::filesystem::is_regular_file(schemaPath) || !std::filesystem::is_regular_file(dictionaryPath)) {
        SetError(error_buffer, error_buffer_size, "offline Chinese dictionary package is incomplete");
        return 0;
    }
    RimeApi* api = rime_get_api();
    if (!api || !api->setup || !api->deployer_initialize || !api->initialize ||
        !api->deploy || !api->finalize || !api->run_task || !api->get_user_id) {
        SetError(error_buffer, error_buffer_size, "librime deployer API is unavailable");
        return 0;
    }
    RIME_STRUCT(RimeTraits, traits);
    traits.data_size = sizeof(traits) - sizeof(traits.data_size);
    bool setupComplete = false;
    try {
        static const char* modules[] = {"default", "deployer", "octagram", "lua", "predict", "t9",
                                        "cayboard_candidate_policy", nullptr};
        const std::string logDirectory = userDirectory + "/logs";
        std::filesystem::create_directories(userDirectory);
        std::filesystem::create_directories(logDirectory);
        traits.shared_data_dir = sharedDirectory.c_str();
        traits.user_data_dir = userDirectory.c_str();
        traits.app_name = "cayboard.engine";
        traits.distribution_name = "Cayboard";
        traits.distribution_code_name = "cayboard";
        traits.distribution_version = kVersion;
        traits.log_dir = logDirectory.c_str();
        traits.min_log_level = 1;
        const std::string stagingDirectory =
            (std::filesystem::path(userDirectory) / "builds" / revision).string();
        const std::string prebuiltDirectory =
            (std::filesystem::path(sharedDirectory) / "build").string();
        std::filesystem::create_directories(stagingDirectory);
        traits.prebuilt_data_dir = prebuiltDirectory.c_str();
        traits.staging_dir = stagingDirectory.c_str();
        traits.modules = modules;
        RegisterCayboardModules();
        api->setup(&traits);
        setupComplete = true;
        api->deployer_initialize(&traits);
        if (!api->run_task("clean_old_log_files") || !api->run_task("installation_update"))
            throw std::runtime_error("Rime could not create installation metadata");
        const char* installedUserID = api->get_user_id();
        if (!installedUserID || !*installedUserID)
            throw std::runtime_error("Rime did not create an installation identity");
        g_userId = installedUserID;
        ConfigureSyncDirectory(userDirectory);
        api->initialize(&traits);
        const bool deployed = api->run_task("workspace_update") &&
            api->run_task("user_dict_upgrade") &&
            api->run_task("cleanup_trash") && api->deploy();
        if (!deployed) {
            SetError(error_buffer, error_buffer_size, "Rime could not compile the offline dictionaries");
            api->finalize();
            setupComplete = false;
            rime::T9DigitUserDict::ReleaseDb();
            return 0;
        }
        const std::string persistedUserID = api->get_user_id();
        api->finalize();
        setupComplete = false;
        if (persistedUserID.empty())
            throw std::runtime_error("Rime did not create an installation identity");
        for (const char* schema : {kT9Schema, "cayboard_pinyin"}) {
            const auto prism = std::filesystem::path(stagingDirectory) / (std::string(schema) + ".prism.bin");
            if (!std::filesystem::is_regular_file(prism))
                throw std::runtime_error(std::string("Rime did not build the ") + schema + " keyboard schema");
        }
        const auto installationIDPath =
            std::filesystem::path(userDirectory).parent_path() / "installation.id";
        const auto pendingIDPath = installationIDPath.string() + ".tmp";
        {
            std::ofstream output(pendingIDPath, std::ios::binary | std::ios::trunc);
            if (!output || !(output << persistedUserID << "\n"))
                throw std::runtime_error("could not save the Rime installation identity");
        }
        std::error_code ignored;
        std::filesystem::remove(installationIDPath, ignored);
        std::filesystem::rename(pendingIDPath, installationIDPath);
        return 1;
    } catch (const std::exception& exception) {
        SetError(error_buffer, error_buffer_size, exception.what());
        if (setupComplete && api) api->finalize();
        rime::T9DigitUserDict::ReleaseDb();
        return 0;
    } catch (...) {
        SetError(error_buffer, error_buffer_size, "unknown offline dictionary preparation error");
        if (setupComplete && api) api->finalize();
        rime::T9DigitUserDict::ReleaseDb();
        return 0;
    }
}

}  // extern "C"
