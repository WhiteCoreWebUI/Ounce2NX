/* Per-mode profiles: the settings of the console's profile at boot, and the
   live switch when the console is docked, taken out or put on a charger
   (o2n/modeprof.h). */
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

/* The console's charger (psm, as sys-clk's Board::GetProfile reads it):
   O2N_CHARGER_*, or -1 while unknown (psm not open, or a call failed). The
   supervisor reads it about once a second (o2n_modeprof_charger_tick); the
   graphics service thread reads the word. */
static int g_charger = -1;
static bool g_psm_open;
static Result g_psm_rc; /* psmInitialize's result, logged by o2n_modeprof_log_boot */

static const char *charger_text(int c)
{
    switch (c) {
    case O2N_CHARGER_NONE:
        return "no charger";
    case O2N_CHARGER_ENOUGH_POWER:
        return "official charger (enough power)";
    case O2N_CHARGER_LOW_POWER:
        return "USB charger (low power)";
    case O2N_CHARGER_NOT_SUPPORTED:
        return "charger with no supported USB-PD mode";
    default:
        return "charger unknown";
    }
}

static bool any_section(const O2nConfig *cfg)
{
    for (uint32_t m = 0; m < O2N_MODE_COUNT; m++) {
        if (o2n_config_mode_has(cfg, m)) {
            return true;
        }
    }
    return false;
}

/* "[handheld_charging_usb] over [handheld] over the base settings": the
   sections of mode's chain that set anything. */
static void chain_text(const O2nConfig *cfg, uint32_t mode, char *out, size_t outsz)
{
    size_t n = 0;
    out[0] = 0;
    for (int m = (int)mode; m >= 0; m = o2n_mode_parent((uint32_t)m)) {
        if (o2n_config_mode_has(cfg, (uint32_t)m) && n < outsz) {
            int w = snprintf(out + n, outsz - n, "[%s] over ", o2n_mode_name((uint32_t)m));
            n = w > 0 ? n + (size_t)w : n;
        }
    }
    if (n < outsz) {
        snprintf(out + n, outsz - n, "the base settings");
    }
}

uint32_t o2n_modeprof_boot(const O2nConfig *base, O2nConfig *out)
{
    /* The launcher's applet is still open: libnx keeps the mode am gave it. */
    AppletOperationMode op = appletGetOperationMode();
    int opm = op == AppletOperationMode_Console ? 1 : 0;
    o2n_ipc_seed_real_operation_mode(opm);
    /* psm, while sm is open (boot closes it before the game): the session
       stays for the charger polls. Only with sections to switch between. */
    if (any_section(base)) {
        g_psm_rc = psmInitialize();
        g_psm_open = R_SUCCEEDED(g_psm_rc);
    }
    PsmChargerType ct;
    if (g_psm_open && R_SUCCEEDED(psmGetChargerType(&ct))) {
        __atomic_store_n(&g_charger, (int)ct, __ATOMIC_RELEASE);
    }
    uint32_t mode = o2n_mode_profile(opm, __atomic_load_n(&g_charger, __ATOMIC_ACQUIRE));
    o2n_config_for_mode(base, mode, out);
    return mode;
}

void o2n_modeprof_charger_tick(void)
{
    static uint64_t last;
    if (!g_psm_open) {
        return;
    }
    uint64_t now = armGetSystemTick();
    if (last && armTicksToNs(now - last) < 1000000000ull) {
        return;
    }
    last = now;
    PsmChargerType ct;
    Result rc = psmGetChargerType(&ct);
    if (R_FAILED(rc)) {
        O2N_ERR("mode profile: psm GetChargerType failed (0x%x); charger profiles off, "
                "handheld and docked only from now on",
                rc);
        g_psm_open = false;
        __atomic_store_n(&g_charger, -1, __ATOMIC_RELEASE);
        return;
    }
    __atomic_store_n(&g_charger, (int)ct, __ATOMIC_RELEASE);
}

void o2n_modeprof_log_boot(const O2nConfig *base, uint32_t mode)
{
    for (uint32_t i = 0; i < base->ignored_n && i < O2N_IGNORED_MAX; i++) {
        char t[256];
        o2n_config_ignored_text(base, i, t, sizeof(t));
        O2N_ERR("%s", t);
    }
    if (base->ignored_n > O2N_IGNORED_MAX) {
        O2N_ERR("%s: %u more ignored lines in the per-mode sections", O2N_SETTINGS_NAME,
                base->ignored_n - O2N_IGNORED_MAX);
    }
    if (!any_section(base)) {
        return;
    }
    if (!g_psm_open) {
        O2N_ERR("mode profile: psm did not open (0x%x): no charger profiles, handheld and "
                "docked only",
                g_psm_rc);
    }
    char chain[160];
    chain_text(base, mode, chain, sizeof(chain));
    O2N_INFO("mode profile: %s at boot (console %s, %s): %s (the settings line above is this "
             "profile's); dock and charger changes while the game runs switch profile",
             o2n_mode_name(mode), mode == O2N_MODE_DOCKED ? "docked" : "handheld",
             charger_text(__atomic_load_n(&g_charger, __ATOMIC_ACQUIRE)), chain);
}

/* --- the live switch ------------------------------------------------------- */

static struct {
    bool on; /* init ran and a section exists */
    const O2nGameInfo *gi;
    O2nConfig base;  /* the file's settings, sections and all */
    O2nConfig boot;  /* the settings the boot applied */
    O2nConfig cur;   /* what is in effect now (boot's where nothing switched) */
    uint32_t mode;   /* the profile cur is for (O2N_MODE_*) */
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
    __atomic_store_n(&g_mp.on, any_section(base), __ATOMIC_RELEASE);
}

void o2n_modeprof_poll(void)
{
    if (!__atomic_load_n(&g_mp.on, __ATOMIC_ACQUIRE)) {
        return;
    }
    int real = o2n_ipc_real_operation_mode();
    int charger = __atomic_load_n(&g_charger, __ATOMIC_ACQUIRE);
    if (real < 0) {
        return;
    }
    uint32_t mode = o2n_mode_profile(real, charger);
    if (mode == g_mp.mode) {
        return;
    }
    const O2nGameInfo *gi = g_mp.gi;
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
    char chain[160];
    chain_text(&g_mp.base, mode, chain, sizeof(chain));
    O2N_INFO("mode profile: %s (console %s, %s): %s; live: %s; at the next start in this "
             "profile: %s",
             o2n_mode_name(mode), real == 1 ? "docked" : "handheld", charger_text(charger), chain,
             live.items ? live.t : "nothing changes", later[0] ? later : "nothing");
}
