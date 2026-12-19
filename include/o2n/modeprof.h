#pragma once

#include <stdbool.h>
#include <stdint.h>

#include "o2n/config.h"

/*
 * Per-mode profiles (settings.ini sections named after sys-clk's profiles,
 * o2n/config.h O2N_MODE_*): the runtime takes the profile the console is in
 * at boot (docked by am's operation mode, else handheld or a charger profile
 * by psm's charger type, o2n_mode_profile), and when it changes while the
 * game runs (a dock change, a charger in or out) it applies what can change
 * live:
 *   - gpu_skip keys of options whose effects are all live (o2n_option_live);
 *   - fps_limit, for a game whose frame rate the boot does not build into
 *     anything (no present gate, frame steps, scene GPU time or scene_size
 *     sites);
 *   - the upscaler, between none and the one the boot set up;
 *   - the render size, floor and dynamic resolution of a game with live
 *     scene size sites (live.lo/live.hi), when the game's other scene words
 *     stay the same (dynamic resolution only if the boot had it on).
 * (The plan of what can change: o2n/modeplan.h o2n_mode_live_plan.)
 * The rest (options with patches, shader swaps, shader_depth_off or
 * gpu_max_anisotropy lines, texture_size, scene words patched at boot, an
 * upscaler the boot did not set up) applies at the next start in that mode;
 * the switch's log line names them.
 *
 * The switch runs on the graphics service thread between frames (nvn_dk.c
 * present calls o2n_modeprof_poll), the thread that replays draws and so
 * reads the gpu_skip list and the upscaler; the live scene size goes to the
 * presenting game thread through o2n_nvn_live_retarget, and fps_limit is
 * one word the presenting thread reads.
 */

/* Boot, first thing: the console's mode now (from the launcher's applet;
   it seeds o2n_ipc_real_operation_mode) and its charger (opens psm, which
   stays open for o2n_modeprof_charger_tick; without psm, handheld and
   docked only), and out = base with that profile's sections
   (o2n_config_for_mode). Returns the profile (O2N_MODE_*). */
uint32_t o2n_modeprof_boot(const O2nConfig *base, O2nConfig *out);
/* Boot: logs which settings the boot took, the ignored section lines and a
   psm that did not open. */
void o2n_modeprof_log_boot(const O2nConfig *base, uint32_t mode);
/* Boot, before the game: what o2n_modeprof_poll needs (base and boot are
   copied; gi must stay valid while the game runs). */
void o2n_modeprof_init(const O2nGameInfo *gi, const O2nConfig *base, const O2nConfig *boot,
                       uint32_t mode);
/* The supervisor, each round: reads psm's charger type, at most once a
   second (an IPC, so never on the graphics path). A failed read turns the
   charger profiles off, logged once. */
void o2n_modeprof_charger_tick(void);
/* The graphics service thread, at each present: switches the profile when
   the console's real mode or its charger changed (two words; no IPC). */
void o2n_modeprof_poll(void);
