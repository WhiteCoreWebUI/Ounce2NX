#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "o2n/config.h"

/*
 * What the settings app shows for a game's options (game.ini), without the
 * drawing: one row per option, or per group of options ("<group>:<value>",
 * one choice). The app draws the rows; these functions read and change the
 * player's settings (O2nConfig). Host-tested.
 */

typedef struct {
    uint32_t member[O2N_OPTION_MAX]; /* option indexes: the group's members in
                                        game.ini order, or the option itself */
    uint32_t count;
    bool group;
    /* A group member with no patches or shader swaps of its own (the first
       such, as an option index), or -1: it is the game's own code, so it
       names choice 0 instead of being a choice of its own ("Game's own" in
       place of "Default"). Not in member[]. */
    int none_member;
    bool swaps; /* a member swaps shaders: the settings app shows it under Graphics */
} O2nOptionRow;

/* The rows of gi's options, in game.ini order of each row's first member.
   The upscale group has no row here: it is the Upscaling row below. */
uint32_t o2n_option_rows(const O2nGameInfo *gi, O2nOptionRow *rows, uint32_t cap);

/* Choices of a row: a group has its members plus "none" (choice 0: the
   game's own code); a single option has off (0) and on (1). */
uint32_t o2n_option_row_choices(const O2nOptionRow *row);
int o2n_option_row_choice(const O2nGameInfo *gi, const O2nConfig *cfg, const O2nOptionRow *row);
/* Sets the choice. False when settings.ini has no room for another option
   choice (O2N_OPTION_MAX); cfg may then be partly changed. */
bool o2n_option_row_set(const O2nGameInfo *gi, O2nConfig *cfg, const O2nOptionRow *row, int choice);

/* The row's title: the option's label, or for a group the part of its
   first member's label before ": " ("Far detail: Finer" gives "Far
   detail") or else the group name. */
void o2n_option_row_title(const O2nGameInfo *gi, const O2nOptionRow *row, char *out, size_t outsz);
/* A choice's short text: the part of the member's label after ": " or
   else the value after ':' in its name, "Off", "On", or for choice 0 of a
   group the none member's value, else "Default". */
void o2n_option_row_value(const O2nGameInfo *gi, const O2nConfig *cfg, const O2nOptionRow *row,
                          int choice, char *out, size_t outsz);
/* A short sentence about the current choice: the chosen option's note
   line, else the chosen member's label where it is not already the title
   and value. */
void o2n_option_row_note(const O2nGameInfo *gi, const O2nConfig *cfg, const O2nOptionRow *row,
                         char *out, size_t outsz);

/*
 * The Graphics rows of a game with scene_size sites (o2n_scene_choice):
 * Render resolution, Upscaling, FPS limit (o2n_fps_choice_*), Dynamic
 * resolution (O2nConfig dynamic, off or on) and Lowest resolution. Each
 * note is one short sentence. An inactive row's choice does nothing now;
 * the app shows it in the warning colour.
 */
/* Whether gi has these rows: it has scene_size sites. */
bool o2n_graphics_rows(const O2nGameInfo *gi);
/* Render resolution: the choices are o2n_render_sizes ("<w>x<h>"); the
   choice is the size the render setting snaps to. */
uint32_t o2n_render_choice(const O2nGameInfo *gi, const O2nConfig *cfg);
void o2n_render_set(const O2nGameInfo *gi, O2nConfig *cfg, uint32_t choice);
void o2n_size_text(const O2nGameInfo *gi, uint32_t index, char *out, size_t outsz);
void o2n_render_note(const O2nGameInfo *gi, const O2nConfig *cfg, char *out, size_t outsz);
/* Upscaling: choice 0 is None, then the upscale group's members in
   game.ini order, each named by the part of its label after ": " or else
   the value after ':'. Inactive with an upscaler while nothing is drawn
   below the picture (the full render size, no dynamic resolution). */
uint32_t o2n_upscale_choices(const O2nGameInfo *gi);
uint32_t o2n_upscale_choice(const O2nGameInfo *gi, const O2nConfig *cfg);
void o2n_upscale_set(const O2nGameInfo *gi, O2nConfig *cfg, uint32_t choice);
void o2n_upscale_value(const O2nGameInfo *gi, uint32_t choice, char *out, size_t outsz);
void o2n_upscale_note(const O2nGameInfo *gi, const O2nConfig *cfg, char *out, size_t outsz);
bool o2n_upscale_inactive(const O2nGameInfo *gi, const O2nConfig *cfg);
/* Dynamic resolution: inactive when on without an fps limit or without a
   floor below the render resolution. */
void o2n_dynamic_note(const O2nGameInfo *gi, const O2nConfig *cfg, char *out, size_t outsz);
bool o2n_dynamic_inactive(const O2nGameInfo *gi, const O2nConfig *cfg);
/* Lowest resolution: the render sizes below the largest, so choice c is
   render size c + 1 (o2n_size_text). Inactive unless dynamic resolution
   is in effect (off included). */
uint32_t o2n_floor_choices(const O2nGameInfo *gi);
uint32_t o2n_floor_choice(const O2nGameInfo *gi, const O2nConfig *cfg);
void o2n_floor_set(const O2nGameInfo *gi, O2nConfig *cfg, uint32_t choice);
void o2n_floor_note(const O2nGameInfo *gi, const O2nConfig *cfg, char *out, size_t outsz);
bool o2n_floor_inactive(const O2nGameInfo *gi, const O2nConfig *cfg);
/* Whether gi has the Dynamic resolution and Lowest resolution rows: the
   Graphics rows, a size below the largest, and a way to change the scene
   size while the game runs (o2n_scene_dynamic). */
bool o2n_dynamic_rows(const O2nGameInfo *gi);
/* Texture size (O2nConfig texture_size), for every game: choice 0 is Full,
   then o2n_texture_sizes ("2048", ...). A limit draws textures with mip
   levels at most that many pixels on a side. */
uint32_t o2n_texture_choices(void);
uint32_t o2n_texture_choice(const O2nConfig *cfg);
void o2n_texture_set(O2nConfig *cfg, uint32_t choice);
void o2n_texture_value(uint32_t choice, char *out, size_t outsz);
void o2n_texture_note(const O2nConfig *cfg, char *out, size_t outsz);

/* The FPS limit row's note (gi may be NULL: a game without game.ini). */
const char *o2n_fps_note(const O2nGameInfo *gi, const O2nConfig *cfg);

/* Drops choices for options the game no longer declares, and for the
   upscale group (the upscaling setting decides it), in the base settings
   and in the per-mode sections. Only call it with a
   game.ini that loaded, so a missing file loses nothing. */
void o2n_config_prune_options(O2nConfig *cfg, const O2nGameInfo *gi);

/* fps_limit choices: 0 = off, then O2N_FPS_LIMIT_MIN .. O2N_FPS_LIMIT_MAX.
   A game with a present gate (gi->has_present_gate) shows 60 / k frames a
   second, k from 1 to its present_gate_kmax: its choices are off and those
   rates from O2N_FPS_LIMIT_MIN up (k up to 2: off, 30, 60), and a limit
   between them is the rate it gives (40: 30). The same for a game with
   frame steps and no gate (gi->has_frame_steps, k up to its
   frame_steps_kmax). gi may be NULL. */
uint32_t o2n_fps_choice_count(const O2nGameInfo *gi);
uint32_t o2n_fps_choice_value(const O2nGameInfo *gi, uint32_t index);
uint32_t o2n_fps_choice_index(const O2nGameInfo *gi, uint32_t fps_limit);

/* retry_stop choices: 0 = off, then fixed counts. A value between steps
   maps to the next step up. */
uint32_t o2n_retry_choice_count(void);
uint32_t o2n_retry_choice_value(uint32_t index);
uint32_t o2n_retry_choice_index(uint32_t retry_stop);

/*
 * Settings per mode (settings.ini profile sections, o2n/config.h O2N_MODE_*:
 * sys-clk's handheld, handheld_charging, handheld_charging_usb,
 * handheld_charging_official and docked). With them on, the per-mode rows
 * (FPS limit, Render resolution, Upscaling, Dynamic resolution, Lowest
 * resolution, Texture size and the option rows) show and change one
 * profile's settings: a view (o2n_mode_view) the row functions above read
 * and change as they do the base settings, stored back as that profile's
 * section (o2n_mode_view_store: only what differs from what it falls back
 * to; the base settings stay the defaults of every profile).
 */
/* Whether cfg has settings per mode: any section sets anything. */
bool o2n_per_mode_on(const O2nConfig *cfg);
/* Settings per mode off: every section goes; the base settings hold in
   every profile. */
void o2n_per_mode_clear(O2nConfig *cfg);
/* view = mode's settings: cfg with its fallback chain's sections, gi's
   defaults under what none sets (gi may be NULL). */
void o2n_mode_view(const O2nGameInfo *gi, const O2nConfig *cfg, uint32_t mode, O2nConfig *view);
/* Stores view as mode's section (o2n_config_mode_store). False when the
   section has no room for its option choices. */
bool o2n_mode_view_store(const O2nGameInfo *gi, O2nConfig *cfg, uint32_t mode,
                         const O2nConfig *view);
/* Whether mode's setting key (O2N_MODE_SET_*) as cfg has it waits for the
   next start rather than switching when the console changes profile: for
   each profile the console can be in that takes mode's section, reached
   from each other one (o2n_mode_live_plan). Texture size always; FPS limit
   in a game that builds it in at boot; the sizes and the upscaler when
   their values cannot switch live. gi NULL: only Texture size. */
bool o2n_mode_row_waits(const O2nGameInfo *gi, const O2nConfig *cfg, uint32_t mode, uint32_t key);
/* Whether an option row's choice waits for the next start (the options of
   its group change the game's code or shaders as loaded: o2n_option_live). */
bool o2n_mode_option_row_waits(const O2nGameInfo *gi, const O2nOptionRow *row);
/* The note for a row that waits: "Applies at the next start in handheld
   mode", "... while charging", "... on a USB charger", "... on the official
   charger", "... in docked mode". */
const char *o2n_mode_waits_note(uint32_t mode);
/* The "Settings for" row: its choices in order (Handheld, Handheld
   (charging), Handheld (USB charger), Handheld (official charger), Docked)
   as profiles, and back. */
uint32_t o2n_mode_choice_count(void);
uint32_t o2n_mode_choice(uint32_t index);
uint32_t o2n_mode_choice_index(uint32_t mode);
/* A profile's label: the choices' text above. */
const char *o2n_mode_label(uint32_t mode);
/* What a profile falls back to, for the "Settings for" row's note: "No
   settings of its own: uses Handheld (charging)" (the nearest profile in
   its chain with settings, or "the shared settings"), or "Rows it does not
   change follow ..." when it has some. */
void o2n_mode_fallback_note(const O2nConfig *cfg, uint32_t mode, char *out, size_t outsz);

/*
 * The Language row (O2nConfig language, settings.ini's language key; not
 * per mode): the language the game is told. Choice 0 is "Game's default"
 * (no line: game.ini's language, else the console's), then the system's
 * languages in nn's language code order: ja, en-US, fr, de, it, es,
 * zh-CN, ko, nl, pt, ru, zh-TW, en-GB, fr-CA, es-419, zh-Hans, zh-Hant,
 * pt-BR. A code set by hand that is not among them is one more choice at
 * the end, shown as the code.
 */
#define O2N_LANGUAGE_COUNT 18u
/* The code of the system's language index (0 .. O2N_LANGUAGE_COUNT - 1),
   or "". */
const char *o2n_language_code(uint32_t index);
/* The readable name of one of those codes ("English (US)"), or NULL. */
const char *o2n_language_name(const char *code);
uint32_t o2n_language_choices(const O2nConfig *cfg);
uint32_t o2n_language_choice(const O2nConfig *cfg);
/* Choice 0 clears the line; a choice past the system's languages keeps the
   code set by hand. */
void o2n_language_set(O2nConfig *cfg, uint32_t choice);
/* A choice's text: "Game's default", "English (US) - en-US", or the code
   set by hand. */
void o2n_language_value(const O2nConfig *cfg, uint32_t choice, char *out, size_t outsz);
/* The row's note: the language in effect and where it comes from, then
   "Applies at the next start": "Japanese, from game.ini", "English (US),
   from the console", "French, over game.ini's Japanese", "French, over the
   console's English (US)". console: the console's language code
   (o2n_ui_console_language), NULL or "" when unknown ("The console's
   language"). gi may be NULL. */
void o2n_language_note(const O2nGameInfo *gi, const O2nConfig *cfg, const char *console,
                       char *out, size_t outsz);
