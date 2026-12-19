/* Per-mode profiles: the settings of the console's mode at boot, and the
   live switch when the console is docked or taken out (o2n/modeprof.h). */
#include "o2n/modeprof.h"

#include <stdio.h>
#include <string.h>

#include <switch.h>

#include "o2n/gfx.h"
#include "o2n/ipc.h"
#include "o2n/log.h"
#include "o2n/modeplan.h"
#include "o2n/upscale.h"
#include "o2n/util.h"

uint32_t o2n_modeprof_boot(const O2nConfig *base, O2nConfig *out)
{
    /* The launcher's applet is still open: libnx keeps the mode am gave it. */
    AppletOperationMode op = appletGetOperationMode();
    uint32_t mode = op == AppletOperationMode_Console ? O2N_MODE_DOCKED : O2N_MODE_HANDHELD;
    o2n_ipc_seed_real_operation_mode((int)mode);
    o2n_config_for_mode(base, mode, out);
    return mode;
}

void o2n_modeprof_log_boot(const O2nConfig *base, uint32_t mode)
{
    for (uint32_t i = 0; i < base->ignored_n && i < O2N_IGNORED_MAX; i++) {
        char t[200];
        o2n_config_ignored_text(base, i, t, sizeof(t));
        O2N_ERR("%s", t);
    }
    if (base->ignored_n > O2N_IGNORED_MAX) {
        O2N_ERR("%s: %u more ignored lines in the per-mode sections", O2N_SETTINGS_NAME,
                base->ignored_n - O2N_IGNORED_MAX);
    }
    bool any = o2n_config_mode_has(base, O2N_MODE_HANDHELD) ||
               o2n_config_mode_has(base, O2N_MODE_DOCKED);
    if (!any) {
        return;
    }
    O2N_INFO("mode profile: the console is %s at boot: %s (the settings line below is that "
             "mode's); a dock change while the game runs switches profile",
             o2n_mode_name(mode),
             o2n_config_mode_has(base, mode)
                 ? (mode == O2N_MODE_DOCKED ? "[docked] over the base settings"
                                            : "[handheld] over the base settings")
                 : "the base settings (no section for this mode)");
}

/* --- the live switch ------------------------------------------------------- */

static struct {
    bool on; /* init ran and a section exists */
    const O2nGameInfo *gi;
    O2nConfig base;  /* the file's settings, sections and all */
    O2nConfig boot;  /* the settings the boot applied */
    O2nConfig cur;   /* what is in effect now (boot's where nothing switched) */
    uint32_t mode;   /* the mode cur is for */
} g_mp;

/* Scratch of the service thread (too large for its stack together). */
static O2nConfig s_want, s_live;

void o2n_modeprof_init(const O2nGameInfo *gi, const O2nConfig *base, const O2nConfig *boot,
                       uint32_t mode)
{
    g_mp.gi = gi;
    g_mp.base = *base;
    g_mp.boot = *boot;
    g_mp.cur = *boot;
    g_mp.mode = mode;
    __atomic_store_n(&g_mp.on,
                     o2n_config_mode_has(base, O2N_MODE_HANDHELD) ||
                         o2n_config_mode_has(base, O2N_MODE_DOCKED),
                     __ATOMIC_RELEASE);
}

void o2n_modeprof_poll(void)
{
    if (!__atomic_load_n(&g_mp.on, __ATOMIC_ACQUIRE)) {
        return;
    }
    int real = o2n_ipc_real_operation_mode();
    if (real < 0 || (uint32_t)real == g_mp.mode || real >= O2N_MODE_COUNT) {
        return;
    }
    const O2nGameInfo *gi = g_mp.gi;
    uint32_t mode = (uint32_t)real;
    o2n_config_for_mode(&g_mp.base, mode, &s_want);
    o2n_config_game_defaults(&s_want, gi);
    char later[400];
    o2n_mode_live_plan(gi, &g_mp.boot, &s_want, &s_live, later, sizeof(later));
    const O2nConfig *l = &s_live, *c = &g_mp.cur;
    O2nText live;
    o2n_text_init(&live);

    /* gpu_skip */
    uint64_t kl[64], kc[64];
    uint32_t nl = o2n_mode_skip_keys(gi, l, kl, NULL);
    uint32_t nc = o2n_mode_skip_keys(gi, c, kc, NULL);
    if (nl != nc || memcmp(kl, kc, nl * sizeof(kl[0])) != 0) {
        o2n_nvn_set_skip(kl, nl);
        o2n_text_add(&live, "gpu_skip %u shader(s) (was %u)", nl, nc);
    }
    /* Option choices that switched (their gpu_skip keys above). */
    o2n_mode_option_changes(gi, c, l, &live);
    if (l->fps_limit != c->fps_limit) {
        __atomic_store_n(&g_o2n_gfx.fps_limit, l->fps_limit, __ATOMIC_RELAXED);
        if (l->fps_limit) {
            o2n_text_add(&live, "fps_limit %u", l->fps_limit);
        } else {
            o2n_text_add(&live, "fps_limit off");
        }
    }
    uint32_t pu = o2n_present_upscale(gi, l), su = o2n_scene_upscale(gi, l);
    if (pu != o2n_present_upscale(gi, c)) {
        g_o2n_gfx.upscale = pu;
        o2n_text_add(&live, "present upscaler %s", pu ? o2n_up_label(pu) : "none");
    }
    uint32_t su_was = o2n_scene_upscale(gi, c);
    if (su != su_was) {
        /* After a failure (nvn_dk.c scene_stretch_off) it stays off. */
        if (su_was && !g_o2n_gfx.scene_upscale) {
            o2n_text_add(&live, "scene upscaler stays off (it failed)");
        } else {
            g_o2n_gfx.scene_upscale = su;
            o2n_text_add(&live, "scene upscaler %s", su ? o2n_up_label(su) : "none");
        }
    }
    if (o2n_scene_live(gi)) {
        O2nSceneChoice cl, cc;
        o2n_scene_choice(gi, l, &cl);
        o2n_scene_choice(gi, c, &cc);
        if (cl.rw != cc.rw || cl.rh != cc.rh || cl.fw != cc.fw || cl.fh != cc.fh ||
            cl.dyn != cc.dyn) {
            o2n_nvn_live_retarget(cl.rw, cl.rh, cl.fw, cl.fh, cl.dyn);
            if (cl.dyn) {
                o2n_text_add(&live, "scene %ux%u, dynamic down to %ux%u", cl.rw, cl.rh, cl.fw, cl.fh);
            } else {
                o2n_text_add(&live, "scene %ux%u", cl.rw, cl.rh);
            }
        }
    }
    g_mp.cur = *l;
    g_mp.mode = mode;
    O2N_INFO("mode profile: console %s: %s; live: %s; at the next start in this mode: %s",
             o2n_mode_name(mode),
             o2n_config_mode_has(&g_mp.base, mode)
                 ? (mode == O2N_MODE_DOCKED ? "[docked] over the base settings"
                                            : "[handheld] over the base settings")
                 : "the base settings (no section for this mode)",
             live.items ? live.t : "nothing changes", later[0] ? later : "nothing");
}
