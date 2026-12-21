#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "o2n/config.h"

/*
 * What of a per-mode profile can change while the game runs (the runtime's
 * switch, src/runtime/modeprof.c, o2n/modeprof.h), without the switch
 * itself. Host-tested.
 */

/* A line built in parts, ", " between them. */
typedef struct {
    char t[480];
    size_t n;
    uint32_t items;
} O2nText;
void o2n_text_init(O2nText *x);
void o2n_text_add(O2nText *x, const char *fmt, ...) __attribute__((format(printf, 2, 3)));

/* The gpu_skip keys in effect for cfg: lines without an option, and those
   whose option is on. Returns their number (at most 64); *by_opt (may be
   NULL): how many came from options. */
uint32_t o2n_mode_skip_keys(const O2nGameInfo *gi, const O2nConfig *cfg, uint64_t keys[64],
                            uint32_t *by_opt);
/* Whether fps_limit can change while gi runs: nothing the boot builds takes
   it (no present gate, frame steps, scene GPU time or scene_size sites). */
bool o2n_mode_fps_live(const O2nGameInfo *gi);
/* live = want (the settings of the mode the console is in now), with what
   cannot change while the game runs put back to boot's (the settings the
   boot applied):
   - option choices of groups o2n_option_live refuses, and texture_size;
   - fps_limit, unless o2n_mode_fps_live;
   - upscaling, unless its upscaler is none or the one boot's settings set
     up (one a run), in a game without an upscale group or with
     scene_upscale and live members;
   - render, dynamic, dynamic_floor and upscaling when they change a
     scene_size word patched at boot (o2n_scene_patches), and dynamic
     resolution that boot did not have on in a game with live sites (the
     scene GPU time figure is set up at boot).
   later gets those keys with want's values (", " between them; empty for
   none). The upscale group itself is upscaling's. */
void o2n_mode_live_plan(const O2nGameInfo *gi, const O2nConfig *boot, const O2nConfig *want,
                        O2nConfig *live, char *later, size_t latersz);
/* Adds "option <choice>" to x for each option (or group) whose choice
   differs between from and to (the upscale group left out). */
void o2n_mode_option_changes(const O2nGameInfo *gi, const O2nConfig *from, const O2nConfig *to,
                             O2nText *x);
