#ifndef CAYBOARD_NATIVE_ENGINE_H
#define CAYBOARD_NATIVE_ENGINE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CayboardEngineHandle CayboardEngineHandle;

typedef enum CayboardSelectionKind {
    CAYBOARD_SELECTION_ENGINE = 0,
    CAYBOARD_SELECTION_REMEMBERED = 1
} CayboardSelectionKind;

typedef enum CayboardCommand {
    CAYBOARD_COMMAND_INSERT = 0,
    CAYBOARD_COMMAND_DELETE_BACKWARD = 1,
    CAYBOARD_COMMAND_NEXT_CANDIDATE = 2,
    CAYBOARD_COMMAND_SELECT_CANDIDATE = 3,
    CAYBOARD_COMMAND_PREVIOUS_PAGE = 4,
    CAYBOARD_COMMAND_NEXT_PAGE = 5,
    CAYBOARD_COMMAND_COMMIT = 6,
    CAYBOARD_COMMAND_CLEAR = 7,
    CAYBOARD_COMMAND_TOGGLE_ASCII = 8,
    CAYBOARD_COMMAND_TOGGLE_SYMBOLS = 9,
    CAYBOARD_COMMAND_SPACE = 10,
    CAYBOARD_COMMAND_NEWLINE = 11,
    CAYBOARD_COMMAND_LEARN_CANDIDATE = 13,
    CAYBOARD_COMMAND_SELECT_SCHEMA = 14,
    CAYBOARD_COMMAND_SET_ASCII_MODE = 17,
    CAYBOARD_COMMAND_SET_PAGE_SIZE = 18,
    CAYBOARD_COMMAND_TOGGLE_TRADITIONAL = 15,
    CAYBOARD_COMMAND_REFRESH = 16,
    CAYBOARD_COMMAND_SET_TRADITIONAL_MODE = 19,
    CAYBOARD_COMMAND_SET_PUNCTUATION_CANDIDATE_COMMIT = 20,
    CAYBOARD_COMMAND_SET_PHYSICAL_SUGGESTIONS = 21
} CayboardCommand;

typedef struct CayboardInputCommand {
    CayboardCommand command;
    const char* text;
    CayboardSelectionKind selection_kind;
    uint64_t revision;
    int32_t candidate_index;
    const char* candidate_text;
    const char* candidate_comment;
    const char* text_before_cursor;
    const char* text_after_cursor;
    const char* learning_input;
    const char* learning_pinyin;
    const char* learning_text;
    const char* learning_comment;
    const char* learning_decoder_id;
} CayboardInputCommand;

typedef struct CayboardInputCandidate {
    const char* text;
    const char* comment;
    CayboardSelectionKind selection_kind;
    int32_t candidate_index;
    uint64_t revision;
} CayboardInputCandidate;

typedef struct CayboardInputUpdate {
    uint64_t revision;
    const char* decoder_id;
    const char* input;
    const char* preedit;
    const char* committed_text;
    const CayboardInputCandidate* candidates;
    size_t candidate_count;
    uint8_t has_next_candidate;
    uint8_t has_previous_page;
    uint8_t has_next_page;
    uint8_t is_maintenance_mode;
    uint8_t is_ascii;
    uint8_t is_traditional;
    uint8_t has_candidate_learning_event;
    uint8_t has_t9_learning_event;
    const char* const* candidate_order;
    size_t candidate_order_count;
    const char* learning_decoder_id;
    const char* learning_input;
    const char* learning_text;
    const char* learning_comment;
    const char* learning_pinyin;
    const char* const* t9_pinyin_options;
    size_t t9_pinyin_option_count;
    uint8_t t9_left_panel_idle;
    uint8_t is_partial_t9;
} CayboardInputUpdate;

/* All strings and candidate arrays in an update are owned by the engine handle and
 * remain valid until the next apply call or destroy. Calls on one handle must be serialized. */
CayboardEngineHandle* cayboard_engine_create(
    const char* user_data_dir,
    const char* shared_data_dir,
    char* error_buffer,
    size_t error_buffer_size);
/* Compile the bundled dictionaries in the host app before the keyboard extension starts. */
int32_t cayboard_engine_prepare(
    const char* user_data_dir,
    const char* shared_data_dir,
    char* error_buffer,
    size_t error_buffer_size);
/* Call before initialize/prepare to let the embedded Rime engine use the
 * App Group installation identity for its shared sync directory. */
void cayboard_engine_set_user_id(const char* user_id, const char* sync_directory);
void cayboard_engine_set_ascii_mode(CayboardEngineHandle* engine, int32_t enabled);
void cayboard_engine_set_physical_suggestions(CayboardEngineHandle* engine, int32_t enabled);
void cayboard_engine_set_punctuation_candidate_commit(CayboardEngineHandle* engine, int32_t enabled);
void cayboard_engine_set_traditional_mode(CayboardEngineHandle* engine, int32_t enabled);
int32_t cayboard_engine_is_traditional(const CayboardEngineHandle* engine);
int32_t cayboard_engine_is_ascii(const CayboardEngineHandle* engine);
int32_t cayboard_engine_apply(
    CayboardEngineHandle* engine,
    const CayboardInputCommand* command,
    CayboardInputUpdate* update,
    char* error_buffer,
    size_t error_buffer_size);
/* Returns 1 for a full accepted commit, 2 for a partial T9 choice, 0 on stale/rejected input. */
int32_t cayboard_engine_commit(
    CayboardEngineHandle* engine,
    const CayboardInputCandidate* candidate,
    const char* text_before_cursor,
    CayboardInputUpdate* update,
    char* error_buffer,
    size_t error_buffer_size);
void cayboard_engine_destroy(CayboardEngineHandle* engine);
const char* cayboard_engine_version(void);

/* Scalar/string helpers keep C struct layout inside the native ABI. Snapshot
 * strings remain valid until the next apply/commit or destroy; callers must
 * serialize access to a handle. */
int32_t cayboard_engine_apply_utf8(
    CayboardEngineHandle* engine,
    CayboardCommand command,
    const char* text,
    const char* text_before_cursor,
    char* error_buffer,
    size_t error_buffer_size);
int32_t cayboard_engine_select_schema_utf8(CayboardEngineHandle* engine, const char* schema,
                                          char* error_buffer, size_t error_buffer_size);
int32_t cayboard_engine_get_durable_candidate_order_utf8(
    CayboardEngineHandle* engine,
    const char* input,
    const char* const** candidates,
    size_t* candidate_count,
    char* error_buffer,
    size_t error_buffer_size);
int32_t cayboard_engine_learn_candidate_utf8(
    CayboardEngineHandle* engine,
    const char* decoder_id,
    const char* input,
    const char* text,
    const char* comment,
    const char* t9_pinyin,
    char* error_buffer,
    size_t error_buffer_size);
int32_t cayboard_engine_commit_utf8(
    CayboardEngineHandle* engine,
    CayboardSelectionKind selection_kind,
    uint64_t revision,
    int32_t candidate_index,
    const char* candidate_text,
    const char* candidate_comment,
    const char* text_before_cursor,
    char* error_buffer,
    size_t error_buffer_size);
int32_t cayboard_engine_select_t9_pinyin_utf8(
    CayboardEngineHandle* engine,
    uint64_t revision,
    int32_t option_index,
    CayboardInputUpdate* update,
    char* error_buffer,
    size_t error_buffer_size);
int32_t cayboard_engine_snapshot(CayboardEngineHandle* engine, CayboardInputUpdate* update,
                                char* error_buffer, size_t error_buffer_size);
/* Read-only global candidate iterator; does not change the current page/highlight. */
int32_t cayboard_engine_read_candidates(CayboardEngineHandle* engine, size_t from_index, size_t count,
                                        const CayboardInputCandidate** candidates, size_t* candidate_count,
                                        char* error_buffer, size_t error_buffer_size);
void cayboard_engine_acknowledge_commit(CayboardEngineHandle* engine);
uint64_t cayboard_engine_revision(const CayboardEngineHandle* engine);
const char* cayboard_engine_decoder_id(const CayboardEngineHandle* engine);
const char* cayboard_engine_input(const CayboardEngineHandle* engine);
const char* cayboard_engine_preedit(const CayboardEngineHandle* engine);
const char* cayboard_engine_committed_text(const CayboardEngineHandle* engine);
size_t cayboard_engine_candidate_count(const CayboardEngineHandle* engine);
const char* cayboard_engine_candidate_text(const CayboardEngineHandle* engine, size_t index);
const char* cayboard_engine_candidate_comment(const CayboardEngineHandle* engine, size_t index);
int32_t cayboard_engine_candidate_kind(const CayboardEngineHandle* engine, size_t index);
int32_t cayboard_engine_candidate_index(const CayboardEngineHandle* engine, size_t index);
uint64_t cayboard_engine_candidate_revision(const CayboardEngineHandle* engine, size_t index);
size_t cayboard_engine_candidate_order_count(const CayboardEngineHandle* engine);
const char* cayboard_engine_candidate_order_at(const CayboardEngineHandle* engine, size_t index);
int32_t cayboard_engine_has_next_candidate(const CayboardEngineHandle* engine);
int32_t cayboard_engine_has_previous_page(const CayboardEngineHandle* engine);
int32_t cayboard_engine_has_next_page(const CayboardEngineHandle* engine);
int32_t cayboard_engine_is_partial_t9(const CayboardEngineHandle* engine);
int32_t cayboard_engine_is_maintenance_mode(const CayboardEngineHandle* engine);
int32_t cayboard_engine_get_user_id(char* buffer, size_t buffer_size);
int32_t cayboard_engine_has_candidate_learning(const CayboardEngineHandle* engine);
int32_t cayboard_engine_has_t9_learning(const CayboardEngineHandle* engine);
const char* cayboard_engine_learning_decoder_id(const CayboardEngineHandle* engine);
const char* cayboard_engine_learning_input(const CayboardEngineHandle* engine);
const char* cayboard_engine_learning_text(const CayboardEngineHandle* engine);
const char* cayboard_engine_learning_comment(const CayboardEngineHandle* engine);
const char* cayboard_engine_learning_pinyin(const CayboardEngineHandle* engine);

#ifdef __cplusplus
}
#endif

#endif
