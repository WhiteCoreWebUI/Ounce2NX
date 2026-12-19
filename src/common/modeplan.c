/* What of a per-mode profile can change while the game runs (o2n/modeplan.h). */
#include "o2n/modeplan.h"

#include <stdarg.h>
#include <stdio.h>
#include <string.h>

#include "o2n/util.h"

void o2n_text_init(O2nText *x)
{
    x->n = 0;
    x->items = 0;
    x->t[0] = 0;
}

void o2n_text_add(O2nText *x, const char *fmt, ...)
{
    if (x->n + 1 >= sizeof(x->t)) {
        return;
    }
    if (x->items++ && x->n + 2 < sizeof(x->t)) {
        x->t[x->n++] = ',';
        x->t[x->n++] = ' ';
        x->t[x->n] = 0;
    }
    va_list ap;
    va_start(ap, fmt);
    int w = vsnprintf(x->t + x->n, sizeof(x->t) - x->n, fmt, ap);
    va_end(ap);
    if (w > 0) {
        x->n += (size_t)w;
    }
    if (x->n >= sizeof(x->t)) {
        x->n = sizeof(x->t) - 1;
    }
}

uint32_t o2n_mode_skip_keys(const O2nGameInfo *gi, const O2nConfig *cfg, uint64_t keys[64],
                            uint32_t *by_opt)
{
    uint32_t n = 0, opt = 0;
    for (uint32_t i = 0; i < gi->skip_n && n < 64; i++) {
        if (!gi->skip_opt[i] || o2n_option_on(gi, cfg, gi->skip_opt[i] - 1u, NULL)) {
            opt += gi->skip_opt[i] != 0;
            keys[n++] = gi->skip[i];
        }
    }
    if (by_opt) {
        *by_opt = opt;
    }
    return n;
}

bool o2n_mode_fps_live(const O2nGameInfo *gi)
{
    return !gi->has_present_gate && !gi->has_frame_steps && !gi->has_scene_gpu_time &&
           !gi->scene_site_count;
}

/* Scratch for the scene words (one caller at a time: the service thread,
   or a test). */
static O2nPatch s_wa[O2N_SCENE_SITE_MAX], s_wb[O2N_SCENE_SITE_MAX];

/* Whether a and b turn on the same members of option k's group (or k). */
static bool same_on(const O2nGameInfo *gi, const O2nConfig *a, const O2nConfig *b, uint32_t k)
{
    for (uint32_t m = 0; m < gi->option_count; m++) {
        if ((m == k || o2n_option_same_group(gi->option[m].name, gi->option[k].name)) &&
            o2n_option_on(gi, a, m, NULL) != o2n_option_on(gi, b, m, NULL)) {
            return false;
        }
    }
    return true;
}

/* The choice cfg makes for option k's group (the member on, or
   "<group>:none"), or k on/off, for the log. */
static void choice_text(const O2nGameInfo *gi, const O2nConfig *cfg, uint32_t k, char *out,
                        size_t outsz)
{
    size_t g = o2n_option_group_len(gi->option[k].name);
    if (!g) {
        o2n_snprintf(out, outsz, "%s %s", gi->option[k].name,
                     o2n_option_on(gi, cfg, k, NULL) ? "on" : "off");
        return;
    }
    for (uint32_t m = 0; m < gi->option_count; m++) {
        if (o2n_option_same_group(gi->option[m].name, gi->option[k].name) &&
            o2n_option_on(gi, cfg, m, NULL)) {
            o2n_snprintf(out, outsz, "%s", gi->option[m].name);
            return;
        }
    }
    o2n_snprintf(out, outsz, "%.*s:none", (int)g, gi->option[k].name);
}

/* Whether option k is the first of its group (or has none). */
static bool group_first(const O2nGameInfo *gi, uint32_t k)
{
    for (uint32_t m = 0; m < k; m++) {
        if (o2n_option_same_group(gi->option[m].name, gi->option[k].name)) {
            return false;
        }
    }
    return true;
}

static bool in_upscale_group(const O2nGameInfo *gi, uint32_t k)
{
    size_t g = strlen(gi->upscale_group);
    return g && o2n_option_group_len(gi->option[k].name) == g &&
           strncmp(gi->option[k].name, gi->upscale_group, g) == 0;
}

/* Whether cfg's scene words (those patched at boot) are the boot's. */
static bool scene_words_same(const O2nGameInfo *gi, const O2nConfig *a, const O2nConfig *b)
{
    if (!gi->scene_site_count) {
        return true;
    }
    O2nSceneChoice ca, cb;
    char err[160];
    int na = o2n_scene_patches(gi, a, &ca, s_wa, O2N_SCENE_SITE_MAX, err, sizeof(err));
    int nb = o2n_scene_patches(gi, b, &cb, s_wb, O2N_SCENE_SITE_MAX, err, sizeof(err));
    if (na < 0 || nb < 0 || na != nb) {
        return false;
    }
    for (int i = 0; i < na; i++) {
        if (s_wa[i].offset != s_wb[i].offset || s_wa[i].new_word != s_wb[i].new_word ||
            s_wa[i].branch != s_wb[i].branch || strcmp(s_wa[i].module, s_wb[i].module) != 0) {
            return false;
        }
    }
    return true;
}

static void size_text(char *out, size_t outsz, uint32_t w, uint32_t h)
{
    o2n_snprintf(out, outsz, "%ux%u", w, h);
}

void o2n_mode_live_plan(const O2nGameInfo *gi, const O2nConfig *boot, const O2nConfig *want,
                        O2nConfig *live, char *later_out, size_t latersz)
{
    O2nConfig *l = live;
    if (l != want) {
        *l = *want;
    }
    O2nText later_text, *later = &later_text;
    o2n_text_init(later);
    uint32_t boot_up = o2n_present_upscale(gi, boot), boot_scene_up = o2n_scene_upscale(gi, boot);
    char t[48];
    /* Options whose effects are set at boot. */
    for (uint32_t k = 0; k < gi->option_count; k++) {
        if (!group_first(gi, k) || in_upscale_group(gi, k) || o2n_option_live(gi, k) ||
            same_on(gi, l, boot, k)) {
            continue;
        }
        choice_text(gi, l, k, t, sizeof(t));
        o2n_text_add(later, "option %s", t);
        o2n_config_copy_choice(l, boot, gi->option[k].name);
    }
    if (l->texture_size != boot->texture_size) {
        if (l->texture_size) {
            o2n_text_add(later, "texture_size %u", l->texture_size);
        } else {
            o2n_text_add(later, "texture_size full");
        }
        l->texture_size = boot->texture_size;
    }
    if (!o2n_mode_fps_live(gi) && l->fps_limit != boot->fps_limit) {
        if (l->fps_limit) {
            o2n_text_add(later, "fps_limit %u", l->fps_limit);
        } else {
            o2n_text_add(later, "fps_limit off");
        }
        l->fps_limit = boot->fps_limit;
    }
    /* The upscaler: none or the one the boot set up (nvn_upscale.c sets up
       one); an upscale group whose members change the game's code waits. */
    bool up_ok = true;
    if (strcmp(l->upscaling, boot->upscaling) != 0) {
        uint32_t pu = o2n_present_upscale(gi, l), su = o2n_scene_upscale(gi, l);
        up_ok = (!pu || pu == boot_up) && (!su || su == boot_scene_up);
        for (uint32_t k = 0; up_ok && k < gi->option_count; k++) {
            up_ok = !in_upscale_group(gi, k) || o2n_option_live(gi, k);
        }
        if (gi->upscale_group[0] && !gi->scene_upscale) {
            up_ok = false; /* the game upscales itself: its code */
        }
    }
    if (!up_ok) {
        o2n_text_add(later, "upscaling %s", l->upscaling[0] ? l->upscaling : "none");
        memcpy(l->upscaling, boot->upscaling, sizeof(l->upscaling));
    }
    /* Scene sizes: live only through live sites, while the words patched
       at boot stay the same. */
    if (gi->scene_site_count && !scene_words_same(gi, l, boot)) {
        if (l->render_w != boot->render_w || l->render_h != boot->render_h) {
            size_text(t, sizeof(t), l->render_w, l->render_h);
            o2n_text_add(later, "render %s", t);
        }
        if (l->dynamic != boot->dynamic) {
            o2n_text_add(later, "dynamic %s", l->dynamic ? "on" : "off");
        }
        if (l->floor_w != boot->floor_w || l->floor_h != boot->floor_h) {
            size_text(t, sizeof(t), l->floor_w, l->floor_h);
            o2n_text_add(later, "dynamic_floor %s", t);
        }
        if (strcmp(l->upscaling, boot->upscaling) != 0) {
            o2n_text_add(later, "upscaling %s", l->upscaling[0] ? l->upscaling : "none");
        }
        l->render_w = boot->render_w;
        l->render_h = boot->render_h;
        l->dynamic = boot->dynamic;
        l->floor_w = boot->floor_w;
        l->floor_h = boot->floor_h;
        memcpy(l->upscaling, boot->upscaling, sizeof(l->upscaling));
    }
    if (o2n_scene_live(gi)) {
        /* Dynamic resolution needs the scene GPU time figure, which the
           boot sets up only with it on. */
        O2nSceneChoice cl, cb;
        o2n_scene_choice(gi, l, &cl);
        o2n_scene_choice(gi, boot, &cb);
        if (cl.dyn && !cb.dyn) {
            o2n_text_add(later, "dynamic on");
            l->dynamic = false;
        }
    }
    o2n_snprintf(later_out, latersz, "%s", later->t);
}

void o2n_mode_option_changes(const O2nGameInfo *gi, const O2nConfig *from, const O2nConfig *to,
                             O2nText *x)
{
    for (uint32_t k = 0; k < gi->option_count; k++) {
        if (group_first(gi, k) && !in_upscale_group(gi, k) && !same_on(gi, from, to, k)) {
            char t[48];
            choice_text(gi, to, k, t, sizeof(t));
            o2n_text_add(x, "option %s", t);
        }
    }
}
