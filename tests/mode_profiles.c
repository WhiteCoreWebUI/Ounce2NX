/* settings.ini's per-mode sections ([handheld], [docked]; o2n/config.h
 * O2nModeSection): their parsing, the settings of each mode
 * (o2n_config_for_mode), the lines ignored, the writer's round trip, the
 * section edits (o2n_config_mode_store), which options switch live
 * (o2n_option_live), the pruning of options and what switches live
 * (o2n_mode_live_plan). Built on the host with
 * src/common/config.c, modeplan.c and settings_model.c (tests/test_mode_profiles.py). */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "o2n/config.h"
#include "o2n/log.h"
#include "o2n/modeplan.h"
#include "o2n/settings_model.h"

static int g_fail;

#define CHECK(c)                                                                                   \
    do {                                                                                           \
        if (!(c)) {                                                                                \
            printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #c);                                    \
            g_fail++;                                                                              \
        }                                                                                          \
    } while (0)

static const char *g_dir;

static void write_file(const char *name, const char *text, char *path, size_t pathsz)
{
    snprintf(path, pathsz, "%s/%s", g_dir, name);
    FILE *f = fopen(path, "w");
    if (!f) {
        printf("cannot write %s\n", path);
        exit(2);
    }
    fputs(text, f);
    fclose(f);
}

static char *read_file(const char *path)
{
    FILE *f = fopen(path, "r");
    if (!f) {
        printf("cannot read %s\n", path);
        exit(2);
    }
    static char buf[16384];
    size_t n = fread(buf, 1, sizeof(buf) - 1, f);
    buf[n] = 0;
    fclose(f);
    return buf;
}

static O2nConfig *load_settings(const char *text)
{
    char path[512];
    write_file("settings.ini", text, path, sizeof(path));
    O2nConfig *cfg = calloc(1, sizeof(*cfg));
    if (!cfg || !o2n_config_load(cfg, path)) {
        printf("o2n_config_load failed\n");
        exit(2);
    }
    return cfg;
}

static O2nGameInfo *load_game(const char *text)
{
    char path[512];
    write_file("game.ini", text, path, sizeof(path));
    O2nGameInfo *gi = calloc(1, sizeof(*gi));
    if (!gi || !o2n_game_info_load(gi, path)) {
        printf("o2n_game_info_load failed\n");
        exit(2);
    }
    return gi;
}

/* The choice cfg has for option name: 1 on, 0 off, -1 none. */
static int choice(const O2nConfig *cfg, const char *name)
{
    for (uint32_t i = 0; i < cfg->option_count; i++) {
        if (strcmp(cfg->option_name[i], name) == 0) {
            return cfg->option_on[i];
        }
    }
    return -1;
}

static int option_index(const O2nGameInfo *gi, const char *name)
{
    for (uint32_t k = 0; k < gi->option_count; k++) {
        if (strcmp(gi->option[k].name, name) == 0) {
            return (int)k;
        }
    }
    printf("no option %s\n", name);
    exit(2);
}

static bool on(const O2nGameInfo *gi, const O2nConfig *cfg, const char *name)
{
    return o2n_option_on(gi, cfg, (uint32_t)option_index(gi, name), NULL);
}

/* A game.ini like Zelda's: fog and leaves by gpu_skip (live), texture heap
   by patches (at boot), foliage with no effect, an upscale group. */
static const char k_game[] =
    "title_id = 0x0100000000001234\n"
    "option = fog:game on Volumetric fog: On (the game's)\n"
    "option = fog:off off Volumetric fog: Off\n"
    "gpu_skip = @fog:off 9e6b00b050e30801 6ad776ca0a3d72b4\n"
    "option = leaves:game on Tree leaves: On (the game's)\n"
    "option = leaves:off off Tree leaves: Off\n"
    "gpu_skip = @leaves:off d98076e4148db34f\n"
    "option = texheap:game on Texture memory: Game's choice\n"
    "option = texheap:512 off Texture memory: 512 MiB\n"
    "patch = @texheap:512 main+0x31bd908 0x52a20008 0x52a40008 TextureHeap 512\n"
    "option = vsync off Wait for the refresh\n"
    "gpu_skip = 1111111111111111\n";

static void test_parse(void)
{
    O2nConfig *cfg = load_settings("version = 3\n"
                                   "render = 1280x720\n"
                                   "fps_limit = 30\n"
                                   "dynamic = on\n"
                                   "dynamic_floor = 640x360\n"
                                   "texture_size = full\n"
                                   "option = fog:game on\n"
                                   "option = fog:off off\n"
                                   "option = leaves:off off\n"
                                   "\n"
                                   "[handheld]\n"
                                   "# a comment\n"
                                   "render = 960x540\n"
                                   "dynamic_floor = 768x432\n"
                                   "fps_limit = off\n"
                                   "option = fog:off on\n"
                                   "option = leaves:off on\n"
                                   "texture_size = 512\n"
                                   "\n"
                                   "[ docked ]\n"
                                   "fps_limit = 60\n"
                                   "dynamic = off\n"
                                   "upscaling = fsr1\n");
    CHECK(cfg->render_w == 1280 && cfg->fps_limit == 30 && cfg->dynamic);
    CHECK(cfg->option_count == 3);
    const O2nModeSection *h = &cfg->mode[O2N_MODE_HANDHELD];
    const O2nModeSection *d = &cfg->mode[O2N_MODE_DOCKED];
    CHECK(h->set == (O2N_MODE_SET_RENDER | O2N_MODE_SET_FLOOR | O2N_MODE_SET_FPS |
                     O2N_MODE_SET_TEXTURE));
    CHECK(h->render_w == 960 && h->render_h == 540 && h->floor_w == 768 && h->floor_h == 432);
    CHECK(h->fps_limit == 0 && h->texture_size == 512);
    CHECK(h->option_count == 2 && strcmp(h->option_name[0], "fog:off") == 0 && h->option_on[0]);
    CHECK(d->set == (O2N_MODE_SET_FPS | O2N_MODE_SET_DYNAMIC | O2N_MODE_SET_UPSCALING));
    CHECK(d->fps_limit == 60 && !d->dynamic && strcmp(d->upscaling, "fsr1") == 0);
    CHECK(d->option_count == 0);
    CHECK(cfg->ignored_n == 0);
    CHECK(o2n_config_mode_has(cfg, O2N_MODE_HANDHELD) && o2n_config_mode_has(cfg, O2N_MODE_DOCKED));
    CHECK(!o2n_config_mode_has(cfg, 7));

    /* The settings of each mode. */
    O2nConfig *m = calloc(1, sizeof(*m));
    o2n_config_for_mode(cfg, O2N_MODE_HANDHELD, m);
    CHECK(m->render_w == 960 && m->render_h == 540 && m->render_set);
    CHECK(m->floor_w == 768 && m->fps_limit == 0 && m->dynamic && m->texture_size == 512);
    CHECK(m->texture_size_set && !m->upscaling[0]);
    /* fog's base choices (both members) are replaced by the section's. */
    CHECK(choice(m, "fog:game") == -1 && choice(m, "fog:off") == 1 && choice(m, "leaves:off") == 1);
    o2n_config_for_mode(cfg, O2N_MODE_DOCKED, m);
    CHECK(m->render_w == 1280 && m->fps_limit == 60 && !m->dynamic && m->dynamic_set);
    CHECK(strcmp(m->upscaling, "fsr1") == 0 && m->upscaling_set);
    CHECK(choice(m, "fog:game") == 1 && choice(m, "fog:off") == 0 && choice(m, "leaves:off") == 0);
    /* Out of range: the base. */
    o2n_config_for_mode(cfg, 5, m);
    CHECK(memcmp(m, cfg, sizeof(*m)) == 0);
    /* In place. */
    O2nConfig *inplace = calloc(1, sizeof(*inplace));
    *inplace = *cfg;
    o2n_config_for_mode(inplace, O2N_MODE_HANDHELD, inplace);
    o2n_config_for_mode(cfg, O2N_MODE_HANDHELD, m);
    CHECK(memcmp(m, inplace, sizeof(*m)) == 0);

    /* With the game: what is on in each mode. */
    O2nGameInfo *gi = load_game(k_game);
    o2n_config_for_mode(cfg, O2N_MODE_HANDHELD, m);
    CHECK(on(gi, m, "fog:off") && !on(gi, m, "fog:game") && on(gi, m, "leaves:off"));
    CHECK(on(gi, m, "texheap:game"));
    o2n_config_for_mode(cfg, O2N_MODE_DOCKED, m);
    CHECK(!on(gi, m, "fog:off") && on(gi, m, "fog:game") && !on(gi, m, "leaves:off"));

    /* A section that turns a member off alone: the group goes to none
       (the section decides the group, as the base's lines would). */
    O2nConfig *g = load_settings("option = fog:off on\n[handheld]\noption = fog:off off\n");
    o2n_config_for_mode(g, O2N_MODE_HANDHELD, m);
    CHECK(!on(gi, m, "fog:off") && !on(gi, m, "fog:game"));
    o2n_config_for_mode(g, O2N_MODE_DOCKED, m);
    CHECK(on(gi, m, "fog:off"));
    free(g);
    free(inplace);
    free(m);
    free(gi);
    free(cfg);
}

static void test_bad_lines(void)
{
    O2nConfig *cfg = load_settings("fps_limit = 30\n"            /* 1 */
                                   "[handheld]\n"                /* 2 */
                                   "fps_limit = 90\n"            /* 3: out of range */
                                   "log_level = debug\n"         /* 4: not per mode */
                                   "render = big\n"              /* 5: bad value */
                                   "option = fog:off maybe\n"    /* 6: bad value */
                                   "option = fog:off on\n"       /* 7 */
                                   "no equals sign here\n"       /* 8: skipped */
                                   "[tv]\n"                      /* 9: unknown section */
                                   "fps_limit = 20\n"            /* 10: in [tv], skipped */
                                   "[docked]\n"                  /* 11 */
                                   "fps_limit = 45\n"            /* 12 */
                                   "texture_heap = 3\n");        /* 13: unknown key */
    CHECK(cfg->fps_limit == 30);
    CHECK(cfg->log_level == O2N_LOG_INFO); /* the section's line did not reach the base */
    const O2nModeSection *h = &cfg->mode[O2N_MODE_HANDHELD];
    CHECK(h->set == 0 && h->option_count == 1 && h->option_on[0]);
    CHECK(cfg->mode[O2N_MODE_DOCKED].set == O2N_MODE_SET_FPS);
    CHECK(cfg->mode[O2N_MODE_DOCKED].fps_limit == 45);
    CHECK(cfg->ignored_n == 6);
    CHECK(cfg->ignored[0].line == 3 && cfg->ignored[0].reason == O2N_IGNORED_VALUE);
    CHECK(cfg->ignored[1].line == 4 && cfg->ignored[1].reason == O2N_IGNORED_KEY);
    CHECK(strcmp(cfg->ignored[1].key, "log_level") == 0);
    CHECK(cfg->ignored[1].section == O2N_MODE_HANDHELD);
    CHECK(cfg->ignored[2].line == 5 && cfg->ignored[2].reason == O2N_IGNORED_VALUE);
    CHECK(cfg->ignored[3].line == 6 && cfg->ignored[3].reason == O2N_IGNORED_VALUE);
    CHECK(cfg->ignored[4].line == 9 && cfg->ignored[4].reason == O2N_IGNORED_SECTION);
    CHECK(strcmp(cfg->ignored[4].key, "tv") == 0);
    CHECK(cfg->ignored[5].line == 13 && cfg->ignored[5].reason == O2N_IGNORED_KEY);
    CHECK(cfg->ignored[5].section == O2N_MODE_DOCKED);
    char t[200];
    o2n_config_ignored_text(cfg, 1, t, sizeof(t));
    CHECK(strstr(t, "line 4") && strstr(t, "[handheld] log_level") && strstr(t, "not a per-mode"));
    o2n_config_ignored_text(cfg, 4, t, sizeof(t));
    CHECK(strstr(t, "[tv]") != NULL);
    o2n_config_ignored_text(cfg, 99, t, sizeof(t));
    CHECK(strcmp(t, "?") == 0);
    free(cfg);

    /* More than O2N_IGNORED_MAX: counted, the first kept. */
    char text[2048] = "[docked]\n";
    for (int i = 0; i < 12; i++) {
        strcat(text, "overlay = on\n");
    }
    cfg = load_settings(text);
    CHECK(cfg->ignored_n == 12 && cfg->ignored[O2N_IGNORED_MAX - 1].line == O2N_IGNORED_MAX + 1);
    CHECK(!cfg->overlay);
    free(cfg);

    /* A section's option table full: the rest ignored. */
    char big[8192] = "[handheld]\n";
    for (int i = 0; i < O2N_OPTION_MAX + 2; i++) {
        char l[64];
        snprintf(l, sizeof(l), "option = o%d on\n", i);
        strcat(big, l);
    }
    cfg = load_settings(big);
    CHECK(cfg->mode[O2N_MODE_HANDHELD].option_count == O2N_OPTION_MAX);
    CHECK(cfg->ignored_n == 2 && cfg->ignored[0].reason == O2N_IGNORED_FULL);
    free(cfg);
}

static void test_round_trip(void)
{
    static const char text[] = "render = 1280x720\n"
                               "fps_limit = 30\n"
                               "option = fog:game on\n"
                               "[handheld]\n"
                               "render = 960x540\n"
                               "dynamic = on\n"
                               "dynamic_floor = 640x360\n"
                               "fps_limit = off\n"
                               "upscaling = none\n"
                               "texture_size = full\n"
                               "option = fog:off on\n"
                               "option = leaves:off on\n"
                               "[docked]\n"
                               "fps_limit = 60\n"
                               "texture_size = 1024\n";
    O2nConfig *a = load_settings(text);
    char path[512];
    snprintf(path, sizeof(path), "%s/saved.ini", g_dir);
    CHECK(o2n_config_save(a, path));
    char *saved = read_file(path);
    CHECK(strstr(saved, "\n[handheld]\nfps_limit = off\nrender = 960x540\ndynamic = on\n"
                        "dynamic_floor = 640x360\nupscaling = none\ntexture_size = full\n"
                        "option = fog:off on\noption = leaves:off on\n") != NULL);
    CHECK(strstr(saved, "\n[docked]\nfps_limit = 60\ntexture_size = 1024\n") != NULL);
    /* The sections come after every base key. */
    CHECK(strstr(saved, "[handheld]") > strstr(saved, "option = fog:game on"));
    O2nConfig *b = calloc(1, sizeof(*b));
    CHECK(o2n_config_load(b, path));
    CHECK(memcmp(a->mode, b->mode, sizeof(a->mode)) == 0);
    CHECK(b->ignored_n == 0);
    /* Saved again: the same bytes. */
    char copy[16384];
    snprintf(copy, sizeof(copy), "%s", saved);
    CHECK(o2n_config_save(b, path));
    CHECK(strcmp(read_file(path), copy) == 0);

    /* The settings app's edits of the base keep the sections. */
    O2nGameInfo *gi = load_game(k_game);
    o2n_config_game_defaults(b, gi);
    O2nOptionRow rows[O2N_OPTION_MAX];
    uint32_t n = o2n_option_rows(gi, rows, O2N_OPTION_MAX);
    CHECK(n == 4);
    CHECK(o2n_option_row_set(gi, b, &rows[1], 1)); /* leaves: off, in the base */
    b->fps_limit = 40;
    o2n_config_prune_options(b, gi);
    CHECK(o2n_config_save(b, path));
    O2nConfig *c = calloc(1, sizeof(*c));
    CHECK(o2n_config_load(c, path));
    CHECK(memcmp(a->mode, c->mode, sizeof(a->mode)) == 0);
    CHECK(c->fps_limit == 40 && choice(c, "leaves:off") == 1);

    /* No sections: none written. */
    O2nConfig *plain = load_settings("fps_limit = 30\n");
    CHECK(o2n_config_save(plain, path));
    CHECK(strchr(read_file(path), '[') == NULL);
    free(plain);
    free(c);
    free(gi);
    free(b);
    free(a);
}

static void test_store_and_prune(void)
{
    O2nGameInfo *gi = load_game(k_game);
    O2nConfig *cfg = load_settings("fps_limit = 30\nrender = 1280x720\n"
                                   "option = texheap:512 on\noption = vsync on\n"
                                   "[docked]\nfps_limit = 60\n");
    o2n_config_game_defaults(cfg, gi);
    O2nConfig *view = calloc(1, sizeof(*view));
    O2nOptionRow rows[O2N_OPTION_MAX];
    uint32_t n = o2n_option_rows(gi, rows, O2N_OPTION_MAX);
    CHECK(n == 4); /* fog, leaves, texheap, vsync */

    /* Handheld: fog off, leaves off, 960x540; vsync as the base. */
    o2n_config_for_mode(cfg, O2N_MODE_HANDHELD, view);
    CHECK(o2n_option_row_set(gi, view, &rows[0], 1));
    CHECK(o2n_option_row_set(gi, view, &rows[1], 1));
    view->render_w = 960;
    view->render_h = 540;
    CHECK(o2n_config_mode_store(cfg, gi, O2N_MODE_HANDHELD, view));
    const O2nModeSection *h = &cfg->mode[O2N_MODE_HANDHELD];
    CHECK(h->set == O2N_MODE_SET_RENDER && h->render_w == 960);
    CHECK(h->option_count == 4); /* both members of fog and of leaves */
    O2nConfig *m = calloc(1, sizeof(*m));
    o2n_config_for_mode(cfg, O2N_MODE_HANDHELD, m);
    CHECK(on(gi, m, "fog:off") && on(gi, m, "leaves:off") && on(gi, m, "texheap:512"));
    CHECK(on(gi, m, "vsync") && m->fps_limit == 30);
    /* Docked: back to the base for fps: its section empties. */
    o2n_config_for_mode(cfg, O2N_MODE_DOCKED, view);
    CHECK(view->fps_limit == 60);
    view->fps_limit = 30;
    CHECK(o2n_config_mode_store(cfg, gi, O2N_MODE_DOCKED, view));
    CHECK(!o2n_config_mode_has(cfg, O2N_MODE_DOCKED));
    /* A view that takes the game's default where the base has a line:
       written out member by member. */
    o2n_config_for_mode(cfg, O2N_MODE_DOCKED, view);
    CHECK(o2n_option_row_set(gi, view, &rows[2], 0)); /* texheap: the game's (none member) */
    CHECK(o2n_config_mode_store(cfg, gi, O2N_MODE_DOCKED, view));
    o2n_config_for_mode(cfg, O2N_MODE_DOCKED, m);
    CHECK(on(gi, m, "texheap:game") && !on(gi, m, "texheap:512"));
    CHECK(cfg->mode[O2N_MODE_DOCKED].set == 0 && cfg->mode[O2N_MODE_DOCKED].option_count == 2);
    /* Without gi: by the lines. */
    O2nConfig *lines = load_settings("option = a on\n");
    O2nConfig *lv = calloc(1, sizeof(*lv));
    *lv = *lines;
    CHECK(o2n_config_mode_store(lines, NULL, O2N_MODE_HANDHELD, lv));
    CHECK(!o2n_config_mode_has(lines, O2N_MODE_HANDHELD));
    o2n_config_set_option(lv, "a", false);
    o2n_config_set_option(lv, "b", true);
    CHECK(o2n_config_mode_store(lines, NULL, O2N_MODE_HANDHELD, lv));
    CHECK(lines->mode[O2N_MODE_HANDHELD].option_count == 2);
    CHECK(!o2n_config_mode_store(lines, NULL, O2N_MODE_COUNT, lv));

    /* Pruning reaches the sections. */
    O2nConfig *p = load_settings("option = gone on\n[handheld]\noption = gone on\n"
                                 "option = fog:off on\n[docked]\noption = old:x off\n");
    o2n_config_prune_options(p, gi);
    CHECK(p->option_count == 0);
    CHECK(p->mode[O2N_MODE_HANDHELD].option_count == 1);
    CHECK(strcmp(p->mode[O2N_MODE_HANDHELD].option_name[0], "fog:off") == 0);
    CHECK(p->mode[O2N_MODE_DOCKED].option_count == 0);

    /* copy_choice: the whole group. */
    O2nConfig *dst = load_settings("option = fog:game on\noption = vsync on\n");
    O2nConfig *src = load_settings("option = fog:off on\noption = fog:game off\n");
    CHECK(o2n_config_copy_choice(dst, src, "fog:game"));
    CHECK(choice(dst, "fog:off") == 1 && choice(dst, "fog:game") == 0 && choice(dst, "vsync") == 1);
    CHECK(o2n_config_copy_choice(dst, src, "vsync"));
    CHECK(choice(dst, "vsync") == -1);

    /* Which options switch live. */
    CHECK(o2n_option_live(gi, (uint32_t)option_index(gi, "fog:off")));
    CHECK(o2n_option_live(gi, (uint32_t)option_index(gi, "fog:game")));
    CHECK(o2n_option_live(gi, (uint32_t)option_index(gi, "leaves:off")));
    CHECK(!o2n_option_live(gi, (uint32_t)option_index(gi, "texheap:game"))); /* its group patches */
    CHECK(o2n_option_live(gi, (uint32_t)option_index(gi, "vsync")));
    CHECK(!o2n_option_live(gi, 99));
    free(dst);
    free(src);
    free(p);
    free(lv);
    free(lines);
    free(m);
    free(view);
    free(cfg);
    free(gi);
}

/* What switches live (o2n_mode_live_plan) for a Zelda-like game (options
   only), a game with live scene sites and one whose sizes are patched at
   boot (Pokopia-like). */
static void test_live_plan(void)
{
    O2nGameInfo *gi = load_game(k_game);
    O2nConfig *cfg = load_settings("fps_limit = 60\n"
                                   "[handheld]\n"
                                   "fps_limit = 30\n"
                                   "texture_size = 512\n"
                                   "option = fog:off on\n"
                                   "option = leaves:off on\n"
                                   "option = texheap:512 on\n");
    o2n_config_game_defaults(cfg, gi);
    O2nConfig *boot = calloc(1, sizeof(*boot)), *want = calloc(1, sizeof(*want));
    O2nConfig *live = calloc(1, sizeof(*live));
    char later[400];
    /* Booted handheld, then docked. */
    o2n_config_for_mode(cfg, O2N_MODE_HANDHELD, boot);
    o2n_config_for_mode(cfg, O2N_MODE_DOCKED, want);
    CHECK(o2n_mode_fps_live(gi));
    o2n_mode_live_plan(gi, boot, want, live, later, sizeof(later));
    CHECK(live->fps_limit == 60);
    CHECK(!on(gi, live, "fog:off") && !on(gi, live, "leaves:off"));
    CHECK(on(gi, live, "texheap:512") && live->texture_size == 512); /* the boot's */
    CHECK(strcmp(later, "option texheap:game, texture_size full") == 0);
    uint64_t keys[64];
    uint32_t by_opt;
    CHECK(o2n_mode_skip_keys(gi, boot, keys, &by_opt) == 4 && by_opt == 3);
    CHECK(o2n_mode_skip_keys(gi, live, keys, &by_opt) == 1 && by_opt == 0);
    CHECK(keys[0] == 0x1111111111111111ull);
    O2nText x;
    o2n_text_init(&x);
    o2n_mode_option_changes(gi, boot, live, &x);
    CHECK(strcmp(x.t, "option fog:game, option leaves:game") == 0 && x.items == 2);
    /* Back to handheld: the boot's settings, nothing waits. */
    o2n_config_for_mode(cfg, O2N_MODE_HANDHELD, want);
    o2n_mode_live_plan(gi, boot, want, live, later, sizeof(later));
    CHECK(later[0] == 0 && on(gi, live, "fog:off") && live->fps_limit == 30);
    free(gi);
    free(cfg);

    /* Live scene sites, an upscale group of runtime upscalers. */
    gi = load_game("title_id = 0x0100000000001235\n"
                   "size_step = 32x18\n"
                   "option = up:sharp off Upscaling: Sharp\n"
                   "option = up:fsr1 off Upscaling: FSR 1\n"
                   "upscale = up\n"
                   "scene_upscale = on\n"
                   "scene_size = main+0x100 0x00000000 0x0 handheld.w\n"
                   "scene_size = main+0x104 0x00000000 0x0 handheld.h\n"
                   "scene_size = main+0x200 0x00000000 0x0 live.lo\n"
                   "scene_size = main+0x204 0x00000000 0x0 live.hi\n");
    CHECK(gi->scene_site_count == 4 && !gi->scene_bad_line && !gi->option_bad_line);
    CHECK(o2n_scene_live(gi) && !o2n_mode_fps_live(gi));
    cfg = load_settings("render = 1280x720\nupscaling = fsr1\nfps_limit = 30\n"
                        "dynamic = on\ndynamic_floor = 640x360\n"
                        "[handheld]\nrender = 960x540\ndynamic_floor = 512x288\n"
                        "fps_limit = 20\nupscaling = sharp\n");
    o2n_config_game_defaults(cfg, gi);
    o2n_config_for_mode(cfg, O2N_MODE_DOCKED, boot);
    o2n_config_for_mode(cfg, O2N_MODE_HANDHELD, want);
    o2n_mode_live_plan(gi, boot, want, live, later, sizeof(later));
    /* The picture stays 1280x720 with an upscaler: sizes go live; another
       upscaler and the fps limit wait. */
    CHECK(live->render_w == 960 && live->floor_w == 512 && live->dynamic);
    CHECK(strcmp(live->upscaling, "fsr1") == 0 && live->fps_limit == 30);
    CHECK(strcmp(later, "fps_limit 20, upscaling sharp") == 0);
    /* No upscaler in that mode: the picture becomes the render size, a
       word patched at boot. */
    cfg->mode[O2N_MODE_HANDHELD].upscaling[0] = 0;
    o2n_config_for_mode(cfg, O2N_MODE_HANDHELD, want);
    want->fps_limit = 30;
    o2n_mode_live_plan(gi, boot, want, live, later, sizeof(later));
    CHECK(live->render_w == 1280 && live->floor_w == 640 && strcmp(live->upscaling, "fsr1") == 0);
    CHECK(strcmp(later, "render 960x540, dynamic_floor 512x288, upscaling none") == 0);
    /* Dynamic resolution the boot did not have: waits; the size goes live. */
    boot->dynamic = false;
    o2n_config_for_mode(cfg, O2N_MODE_DOCKED, want);
    want->render_w = 1024;
    want->render_h = 576;
    o2n_mode_live_plan(gi, boot, want, live, later, sizeof(later));
    CHECK(live->render_w == 1024 && !live->dynamic && strcmp(later, "dynamic on") == 0);
    free(gi);
    free(cfg);

    /* Sizes patched at boot (ranked data words): they all wait. */
    gi = load_game("title_id = 0x0100000000001236\n"
                   "size_step = 32x18\n"
                   "scene_size = main+0x100 0x00000000 0x0 handheld.w-1/4\n"
                   "scene_size = main+0x104 0x00000000 0x0 handheld.h-1/4\n");
    CHECK(gi->scene_site_count == 2 && !gi->scene_bad_line && !o2n_scene_live(gi));
    cfg = load_settings("render = 1280x720\n[handheld]\nrender = 960x540\n");
    o2n_config_game_defaults(cfg, gi);
    o2n_config_for_mode(cfg, O2N_MODE_DOCKED, boot);
    o2n_config_for_mode(cfg, O2N_MODE_HANDHELD, want);
    o2n_mode_live_plan(gi, boot, want, live, later, sizeof(later));
    CHECK(live->render_w == 1280 && strcmp(later, "render 960x540") == 0);
    free(gi);
    free(cfg);
    free(boot);
    free(want);
    free(live);
}

/* The settings app's per-mode editing (settings_model.c): views, stores
   through the row functions, and which rows wait for the next start. */
static void test_per_mode_model(void)
{
    O2nGameInfo *gi = load_game(k_game);
    O2nConfig *cfg = load_settings("fps_limit = 30\ntexture_size = full\n");
    o2n_config_game_defaults(cfg, gi);
    CHECK(!o2n_per_mode_on(cfg));
    O2nConfig *view = calloc(1, sizeof(*view));
    O2nOptionRow rows[O2N_OPTION_MAX];
    uint32_t n = o2n_option_rows(gi, rows, O2N_OPTION_MAX);
    CHECK(n == 4);

    /* Handheld: fog and leaves off, textures 512, through the rows. */
    o2n_mode_view(gi, cfg, O2N_MODE_HANDHELD, view);
    CHECK(o2n_option_row_set(gi, view, &rows[0], 1) && o2n_option_row_set(gi, view, &rows[1], 1));
    o2n_texture_set(view, 3);
    CHECK(view->texture_size == 512);
    CHECK(o2n_mode_view_store(gi, cfg, O2N_MODE_HANDHELD, view));
    /* Docked: 60 fps. */
    o2n_mode_view(gi, cfg, O2N_MODE_DOCKED, view);
    CHECK(view->texture_size == 0 && !on(gi, view, "fog:off"));
    view->fps_limit = o2n_fps_choice_value(gi, o2n_fps_choice_index(gi, 60));
    CHECK(o2n_mode_view_store(gi, cfg, O2N_MODE_DOCKED, view));
    CHECK(o2n_per_mode_on(cfg));
    CHECK(cfg->fps_limit == 30 && cfg->texture_size == 0 && cfg->option_count == 0);

    /* Saved and read back: the same modes. */
    char path[512];
    snprintf(path, sizeof(path), "%s/permode.ini", g_dir);
    CHECK(o2n_config_save(cfg, path));
    O2nConfig *back = calloc(1, sizeof(*back));
    CHECK(o2n_config_load(back, path));
    o2n_config_game_defaults(back, gi);
    o2n_mode_view(gi, back, O2N_MODE_HANDHELD, view);
    CHECK(on(gi, view, "fog:off") && on(gi, view, "leaves:off") && view->texture_size == 512);
    CHECK(view->fps_limit == 30);
    o2n_mode_view(gi, back, O2N_MODE_DOCKED, view);
    CHECK(!on(gi, view, "fog:off") && view->fps_limit == 60 && view->texture_size == 0);

    /* Rows that wait for the next start. */
    CHECK(o2n_mode_row_waits(gi, back, O2N_MODE_HANDHELD, O2N_MODE_SET_TEXTURE));
    CHECK(o2n_mode_row_waits(NULL, back, O2N_MODE_HANDHELD, O2N_MODE_SET_TEXTURE));
    CHECK(!o2n_mode_row_waits(NULL, back, O2N_MODE_HANDHELD, O2N_MODE_SET_FPS));
    CHECK(!o2n_mode_row_waits(gi, back, O2N_MODE_DOCKED, O2N_MODE_SET_FPS));
    CHECK(!o2n_mode_option_row_waits(gi, &rows[0])); /* fog: gpu_skip */
    CHECK(!o2n_mode_option_row_waits(gi, &rows[1])); /* leaves */
    CHECK(o2n_mode_option_row_waits(gi, &rows[2]));  /* texheap: patches */
    CHECK(strcmp(o2n_mode_waits_note(O2N_MODE_DOCKED),
                 "Applies at the next start in docked mode") == 0);
    CHECK(strcmp(o2n_mode_waits_note(O2N_MODE_HANDHELD),
                 "Applies at the next start in handheld mode") == 0);

    o2n_per_mode_clear(back);
    CHECK(!o2n_per_mode_on(back));
    free(gi);
    free(cfg);
    free(back);

    /* Sizes patched at boot: a render size that differs between the modes
       waits; the same size does not; fps waits in such a game. */
    gi = load_game("title_id = 0x0100000000001236\n"
                   "size_step = 32x18\n"
                   "scene_size = main+0x100 0x00000000 0x0 handheld.w-1/4\n"
                   "scene_size = main+0x104 0x00000000 0x0 handheld.h-1/4\n");
    cfg = load_settings("render = 1280x720\n");
    o2n_config_game_defaults(cfg, gi);
    CHECK(!o2n_mode_row_waits(gi, cfg, O2N_MODE_HANDHELD, O2N_MODE_SET_RENDER));
    CHECK(o2n_mode_row_waits(gi, cfg, O2N_MODE_HANDHELD, O2N_MODE_SET_FPS));
    o2n_mode_view(gi, cfg, O2N_MODE_HANDHELD, view);
    o2n_render_set(gi, view, 3);
    CHECK(o2n_mode_view_store(gi, cfg, O2N_MODE_HANDHELD, view));
    CHECK(cfg->mode[O2N_MODE_HANDHELD].set == O2N_MODE_SET_RENDER);
    CHECK(o2n_mode_row_waits(gi, cfg, O2N_MODE_HANDHELD, O2N_MODE_SET_RENDER));
    CHECK(o2n_mode_row_waits(gi, cfg, O2N_MODE_DOCKED, O2N_MODE_SET_RENDER));
    CHECK(!o2n_mode_row_waits(gi, cfg, O2N_MODE_HANDHELD, O2N_MODE_SET_UPSCALING));
    free(gi);
    free(cfg);
    free(view);
}

/* sys-clk's profiles: the console's profile, the fallback chain, the
   writer's order, section stores against the fallback and the app's
   labels and notes. */
static void test_charging_profiles(void)
{
    /* The console's profile (sys-clk Board::GetProfile). */
    CHECK(o2n_mode_profile(1, O2N_CHARGER_NONE) == O2N_MODE_DOCKED);
    CHECK(o2n_mode_profile(1, O2N_CHARGER_ENOUGH_POWER) == O2N_MODE_DOCKED);
    CHECK(o2n_mode_profile(0, O2N_CHARGER_NONE) == O2N_MODE_HANDHELD);
    CHECK(o2n_mode_profile(0, O2N_CHARGER_ENOUGH_POWER) == O2N_MODE_CHARGING_OFFICIAL);
    CHECK(o2n_mode_profile(0, O2N_CHARGER_LOW_POWER) == O2N_MODE_CHARGING_USB);
    CHECK(o2n_mode_profile(0, O2N_CHARGER_NOT_SUPPORTED) == O2N_MODE_HANDHELD);
    CHECK(o2n_mode_profile(0, -1) == O2N_MODE_HANDHELD);
    CHECK(o2n_mode_parent(O2N_MODE_CHARGING_USB) == O2N_MODE_CHARGING);
    CHECK(o2n_mode_parent(O2N_MODE_CHARGING_OFFICIAL) == O2N_MODE_CHARGING);
    CHECK(o2n_mode_parent(O2N_MODE_CHARGING) == O2N_MODE_HANDHELD);
    CHECK(o2n_mode_parent(O2N_MODE_HANDHELD) == -1 && o2n_mode_parent(O2N_MODE_DOCKED) == -1);
    CHECK(strcmp(o2n_mode_name(O2N_MODE_CHARGING), "handheld_charging") == 0);
    CHECK(strcmp(o2n_mode_name(O2N_MODE_CHARGING_USB), "handheld_charging_usb") == 0);
    CHECK(strcmp(o2n_mode_name(O2N_MODE_CHARGING_OFFICIAL), "handheld_charging_official") == 0);
    CHECK(strcmp(o2n_mode_name(9), "?") == 0);

    O2nGameInfo *gi = load_game(k_game);
    O2nConfig *cfg = load_settings("fps_limit = 30\nrender = 1280x720\ntexture_size = full\n"
                                   "[handheld]\n"
                                   "fps_limit = 20\n"
                                   "render = 960x540\n"
                                   "option = fog:off on\n"
                                   "option = leaves:off on\n"
                                   "[handheld_charging]\n"
                                   "fps_limit = 30\n"
                                   "option = leaves:off off\n"
                                   "[handheld_charging_official]\n"
                                   "render = 1152x648\n"
                                   "option = fog:off off\n"
                                   "[docked]\n"
                                   "fps_limit = 60\n");
    CHECK(cfg->ignored_n == 0);
    CHECK(o2n_config_mode_has(cfg, O2N_MODE_CHARGING) &&
          o2n_config_mode_has(cfg, O2N_MODE_CHARGING_OFFICIAL) &&
          !o2n_config_mode_has(cfg, O2N_MODE_CHARGING_USB));
    o2n_config_game_defaults(cfg, gi);
    O2nConfig *m = calloc(1, sizeof(*m));
    /* handheld: its own. */
    o2n_config_for_mode(cfg, O2N_MODE_HANDHELD, m);
    CHECK(m->fps_limit == 20 && m->render_w == 960 && on(gi, m, "fog:off") && on(gi, m, "leaves:off"));
    /* handheld_charging: over handheld. */
    o2n_config_for_mode(cfg, O2N_MODE_CHARGING, m);
    CHECK(m->fps_limit == 30 && m->render_w == 960 && on(gi, m, "fog:off") && !on(gi, m, "leaves:off"));
    /* USB: no section, so handheld_charging over handheld. */
    o2n_config_for_mode(cfg, O2N_MODE_CHARGING_USB, m);
    CHECK(m->fps_limit == 30 && m->render_w == 960 && on(gi, m, "fog:off") && !on(gi, m, "leaves:off"));
    /* Official: its own over handheld_charging over handheld. */
    o2n_config_for_mode(cfg, O2N_MODE_CHARGING_OFFICIAL, m);
    CHECK(m->fps_limit == 30 && m->render_w == 1152 && !on(gi, m, "fog:off"));
    CHECK(!on(gi, m, "leaves:off") && m->texture_size == 0);
    /* docked: its own over the base, never handheld's. */
    o2n_config_for_mode(cfg, O2N_MODE_DOCKED, m);
    CHECK(m->fps_limit == 60 && m->render_w == 1280 && !on(gi, m, "fog:off"));
    /* The nearest section a profile falls back to. */
    CHECK(o2n_mode_fallback(cfg, O2N_MODE_CHARGING_USB) == O2N_MODE_CHARGING);
    CHECK(o2n_mode_fallback(cfg, O2N_MODE_CHARGING_OFFICIAL) == O2N_MODE_CHARGING);
    CHECK(o2n_mode_fallback(cfg, O2N_MODE_CHARGING) == O2N_MODE_HANDHELD);
    CHECK(o2n_mode_fallback(cfg, O2N_MODE_HANDHELD) == -1);
    CHECK(o2n_mode_fallback(cfg, O2N_MODE_DOCKED) == -1);

    /* The writer: sys-clk's order, read back the same. */
    char path[512];
    snprintf(path, sizeof(path), "%s/charging.ini", g_dir);
    CHECK(o2n_config_save(cfg, path));
    char *saved = read_file(path);
    const char *d = strstr(saved, "\n[docked]\n"), *o = strstr(saved, "\n[handheld_charging_official]\n");
    const char *c = strstr(saved, "\n[handheld_charging]\n"), *h = strstr(saved, "\n[handheld]\n");
    CHECK(d && o && c && h && d < o && o < c && c < h);
    CHECK(strstr(saved, "[handheld_charging_usb]") == NULL);
    O2nConfig *back = calloc(1, sizeof(*back));
    CHECK(o2n_config_load(back, path));
    CHECK(memcmp(back->mode, cfg->mode, sizeof(cfg->mode)) == 0 && back->ignored_n == 0);
    char copy[16384];
    snprintf(copy, sizeof(copy), "%s", saved);
    CHECK(o2n_config_save(back, path));
    CHECK(strcmp(read_file(path), copy) == 0);

    /* Stores keep only what differs from the fallback. */
    O2nConfig *view = calloc(1, sizeof(*view));
    o2n_mode_view(gi, back, O2N_MODE_CHARGING_USB, view);
    CHECK(view->fps_limit == 30 && view->render_w == 960);
    view->fps_limit = 40;
    CHECK(o2n_mode_view_store(gi, back, O2N_MODE_CHARGING_USB, view));
    CHECK(back->mode[O2N_MODE_CHARGING_USB].set == O2N_MODE_SET_FPS);
    CHECK(back->mode[O2N_MODE_CHARGING_USB].option_count == 0);
    /* Back to handheld_charging's value: the section empties again. */
    view->fps_limit = 30;
    CHECK(o2n_mode_view_store(gi, back, O2N_MODE_CHARGING_USB, view));
    CHECK(!o2n_config_mode_has(back, O2N_MODE_CHARGING_USB));
    /* handheld_charging set to what handheld gives: dropped from it. */
    o2n_mode_view(gi, back, O2N_MODE_CHARGING, view);
    view->fps_limit = 20;
    CHECK(o2n_mode_view_store(gi, back, O2N_MODE_CHARGING, view));
    CHECK(!(back->mode[O2N_MODE_CHARGING].set & O2N_MODE_SET_FPS));
    CHECK(back->mode[O2N_MODE_CHARGING].option_count == 2); /* leaves off: both members */

    /* The app's row and notes. */
    CHECK(o2n_mode_choice_count() == 5);
    CHECK(o2n_mode_choice(0) == O2N_MODE_HANDHELD && o2n_mode_choice(1) == O2N_MODE_CHARGING);
    CHECK(o2n_mode_choice(2) == O2N_MODE_CHARGING_USB);
    CHECK(o2n_mode_choice(3) == O2N_MODE_CHARGING_OFFICIAL && o2n_mode_choice(4) == O2N_MODE_DOCKED);
    for (uint32_t i = 0; i < 5; i++) {
        CHECK(o2n_mode_choice_index(o2n_mode_choice(i)) == i);
    }
    CHECK(strcmp(o2n_mode_label(O2N_MODE_CHARGING_USB), "Handheld (USB charger)") == 0);
    CHECK(strcmp(o2n_mode_label(O2N_MODE_CHARGING_OFFICIAL), "Handheld (official charger)") == 0);
    CHECK(strcmp(o2n_mode_label(O2N_MODE_CHARGING), "Handheld (charging)") == 0);
    char n[160];
    o2n_mode_fallback_note(back, O2N_MODE_CHARGING_USB, n, sizeof(n));
    CHECK(strcmp(n, "No settings of its own: uses Handheld (charging)") == 0);
    o2n_mode_fallback_note(back, O2N_MODE_CHARGING_OFFICIAL, n, sizeof(n));
    CHECK(strcmp(n, "Rows it does not change follow Handheld (charging)") == 0);
    o2n_mode_fallback_note(back, O2N_MODE_DOCKED, n, sizeof(n));
    CHECK(strcmp(n, "Rows it does not change follow the shared settings") == 0);
    O2nConfig *empty = load_settings("fps_limit = 30\n[handheld]\nfps_limit = 20\n");
    o2n_mode_fallback_note(empty, O2N_MODE_CHARGING_OFFICIAL, n, sizeof(n));
    CHECK(strcmp(n, "No settings of its own: uses Handheld") == 0);
    o2n_mode_fallback_note(empty, O2N_MODE_DOCKED, n, sizeof(n));
    CHECK(strcmp(n, "No settings of its own: uses the shared settings") == 0);
    CHECK(strcmp(o2n_mode_waits_note(O2N_MODE_CHARGING_USB),
                 "Applies at the next start on a USB charger") == 0);
    CHECK(o2n_per_mode_on(empty));
    /* A charging section alone turns settings per mode on. */
    O2nConfig *only = load_settings("[handheld_charging_usb]\nfps_limit = 40\n");
    CHECK(o2n_per_mode_on(only));
    o2n_per_mode_clear(only);
    CHECK(!o2n_per_mode_on(only));

    /* What waits: texture always; options with patches through their rows;
       the live plan from handheld to the official charger. */
    O2nConfig *live = calloc(1, sizeof(*live)), *from = calloc(1, sizeof(*from));
    char later[400];
    o2n_mode_view(gi, cfg, O2N_MODE_HANDHELD, from);
    o2n_mode_view(gi, cfg, O2N_MODE_CHARGING_OFFICIAL, view);
    o2n_mode_live_plan(gi, from, view, live, later, sizeof(later));
    CHECK(live->fps_limit == 30 && !on(gi, live, "fog:off") && later[0] == 0);
    CHECK(o2n_mode_row_waits(gi, cfg, O2N_MODE_CHARGING, O2N_MODE_SET_TEXTURE));
    CHECK(!o2n_mode_row_waits(gi, cfg, O2N_MODE_CHARGING, O2N_MODE_SET_FPS));
    free(live);
    free(from);
    free(only);
    free(empty);
    free(view);
    free(back);
    free(m);
    free(cfg);
    free(gi);
}

int main(int argc, char **argv)
{
    g_dir = argc > 1 ? argv[1] : ".";
    test_parse();
    test_bad_lines();
    test_round_trip();
    test_store_and_prune();
    test_live_plan();
    test_per_mode_model();
    test_charging_profiles();
    if (g_fail) {
        printf("%d check(s) failed\n", g_fail);
        return 1;
    }
    printf("mode profiles passed\n");
    return 0;
}
