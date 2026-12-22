/* The game.ini keys of the engine switches (o2n/config.h), read by
 * o2n_game_info_load: their defaults, good values and the bad lines the boot
 * refuses. Built on the host with src/common/config.c (tests/test_config_switches.py). */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "o2n/config.h"
#include "o2n/cardwhen.h"
#include "o2n/membudget.h"

static int g_fail;

#define CHECK(c)                                                                                   \
    do {                                                                                           \
        if (!(c)) {                                                                                \
            printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #c);                                    \
            g_fail++;                                                                              \
        }                                                                                          \
    } while (0)

static O2nGameInfo *load(const char *dir, const char *text)
{
    char path[512];
    snprintf(path, sizeof(path), "%s/game.ini", dir);
    FILE *f = fopen(path, "w");
    if (!f) {
        printf("cannot write %s\n", path);
        exit(2);
    }
    fputs(text, f);
    /* Last, so the bad lines keep their numbers: a game.ini needs its title. */
    fputs("title_id = 0x0123456789abcdef\n", f);
    fclose(f);
    O2nGameInfo *gi = calloc(1, sizeof(*gi));
    if (!gi || !o2n_game_info_load(gi, path)) {
        printf("o2n_game_info_load failed for:\n%s", text);
        exit(2);
    }
    return gi;
}

int main(int argc, char **argv)
{
    const char *dir = argc > 1 ? argv[1] : ".";

    O2nGameInfo *gi = load(dir, "title_id = 0x0123456789abcdef\n");
    CHECK(!gi->trails_off && !gi->backoff_ms && !gi->headroom_set && !gi->small_headroom_set);
    CHECK(!gi->pool_share_kib && !gi->reserve_mib && !gi->mesh_task_args && !gi->mesh_indexed);
    CHECK(!gi->mesh_cond);
    CHECK(!gi->black_watch && !gi->clear_known && !gi->watch_bad_line);
    CHECK(!gi->data_invalidate && !gi->data_invalidate_bad_line);
    CHECK(!gi->mesh_batch && !gi->mesh_batch_ntasks && !gi->mesh_batch_bad_line);
    CHECK(!gi->mesh_batch_ind && !gi->mesh_batch_ind_bad_line);
    CHECK(!gi->mesh_cond_ind && !gi->mesh_cond_ind_bad_line);
    CHECK(!gi->mesh_empty && !gi->mesh_empty_bad_line);
    CHECK(!gi->mesh_hidden && !gi->mesh_hidden_n && !gi->mesh_hidden_bad_line);
    CHECK(!gi->tex_bind && !gi->tex_bind_bad_line);
    CHECK(!gi->mesh_light && !gi->mesh_light_bad_line);
    CHECK(!gi->game_handheld && !gi->game_mode_bad_line);
    CHECK(!gi->fog_grid && !gi->fog_grid_alternate && !gi->queue_times && !gi->flow_half && !gi->queue_bad_line);
    CHECK(!gi->fog_light_half);
    CHECK(!gi->draw_timing && !gi->draw_timing_bad_line);
    CHECK(!gi->light_cap && !gi->light_cap_alternate && !gi->light_cap_bad_line);
    CHECK(gi->bind_cache == O2N_BIND_CACHE_OFF && !gi->bind_cache_bad_line);
    CHECK(!gi->memory_pack_off && !gi->memory_pack_own && !gi->memory_pack_bad_line);
    CHECK(!gi->memory_pack_steady_mib && !gi->memory_pack_steady_bad_line);
    CHECK(!gi->mesh_cull);
    CHECK(!gi->has_cube_faces && !gi->cube_every && !gi->cube_alternate);
    CHECK(!gi->cube_faces_bad_line);
    CHECK(!gi->buffer_headroom_mib && !gi->buffer_headroom_bad_line);
    CHECK(!gi->trails_bad_line && !gi->backoff_bad_line && !gi->headroom_bad_line);
    CHECK(!gi->pool_share_bad_line && !gi->reserve_bad_line && !gi->mesh_bad_line);
    CHECK(gi->compute_wait == O2N_COMPUTE_WAIT_OFF && !gi->compute_wait_bad_line);
    CHECK(!gi->cond_wait && !gi->cond_wait_bad_line);
    CHECK(!gi->memory_pack_card_mib && !gi->memory_pack_burst && !gi->memory_oom_wait_s);
    CHECK(!gi->memory_warp_bad_line && !gi->memory_pack_card_below_mib);
    CHECK(gi->memory_pack_card_piece_kib == 128 && gi->shader_code_ahead == 2 &&
          gi->shader_code_small && !gi->queue_scratch_kib && !gi->mem_bad_line);
    CHECK(gi->log_write_ms == 2000 && gi->log_sync_ms == 5000 && !gi->log_bad_line);
    CHECK(!gi->memory_budget_mib && !gi->memory_budget_bad_line);
    free(gi);

    gi = load(dir, "memory_game_budget_mib = 512\n"
                   "memory_game_budget_mib = 2048\n");
    CHECK(gi->memory_budget_mib == 2048 && !gi->memory_budget_bad_line);
    free(gi);
    gi = load(dir, "memory_game_budget_mib = 2048\n"
                   "memory_game_budget_mib = 511\n"); /* line 2 */
    CHECK(gi->memory_budget_mib == 2048 && gi->memory_budget_bad_line == 2);
    free(gi);
    gi = load(dir, "memory_game_budget_mib = 16385\n"); /* line 1 */
    CHECK(!gi->memory_budget_mib && gi->memory_budget_bad_line == 1);
    free(gi);

    gi = load(dir, "");
    CHECK(!gi->memory_used_trim_mib && !gi->memory_used_trim_bad_line);
    free(gi);
    gi = load(dir, "memory_used_trim_mib = 8\n");
    CHECK(gi->memory_used_trim_mib == 8 && !gi->memory_used_trim_bad_line);
    free(gi);
    gi = load(dir, "memory_used_trim_mib = 64\n"
                   "memory_used_trim_mib = 65\n"); /* line 2 */
    CHECK(gi->memory_used_trim_mib == 64 && gi->memory_used_trim_bad_line == 2);
    free(gi);
    gi = load(dir, "memory_used_trim_mib = -1\n"); /* line 1 */
    CHECK(!gi->memory_used_trim_mib && gi->memory_used_trim_bad_line == 1);
    free(gi);
    {
        /* o2n/membudget.h */
        const uint64_t M = 1ull << 20, total = 9938 * M;
        CHECK(o2n_budget_used(total, 7000 * M, 1900 * M, 0) == 7000 * M);
        /* while the game sizes its heaps */
        CHECK(o2n_budget_used(total, 7000 * M, 0, 2048 * M) == 7000 * M);
        CHECK(o2n_budget_used(total, 7000 * M, 255 * M, 2048 * M) == 7000 * M);
        CHECK(total - o2n_budget_used(total, 7000 * M, 256 * M, 2048 * M) == 1792 * M);
        CHECK(total - o2n_budget_used(total, 7000 * M, 1952 * M, 2048 * M) == 96 * M);
        /* at and over the budget: none, and never more used than the total */
        CHECK(o2n_budget_used(total, 7000 * M, 2048 * M, 2048 * M) == total);
        CHECK(o2n_budget_used(total, 7000 * M, 2900 * M, 2048 * M) == total);
        /* less is free than the budget leaves */
        CHECK(o2n_budget_used(total, total - 50 * M, 1900 * M, 2048 * M) == total - 50 * M);
        CHECK(o2n_budget_used(total, total + M, 1900 * M, 2048 * M) == total + M);
    }

    gi = load(dir, "memory_pack_card = 1024\n"
                   "memory_pack_card = 64\n"
                   "memory_pack_burst = on\n"
                   "memory_oom_wait = 120\n");
    CHECK(gi->memory_pack_card_mib == 64 && gi->memory_pack_burst == 1);
    CHECK(gi->memory_oom_wait_s == 120 && !gi->memory_warp_bad_line);
    free(gi);
    gi = load(dir, "memory_pack_card = 512\n"
                   "memory_pack_card = 63\n"); /* line 2 */
    CHECK(gi->memory_pack_card_mib == 512 && gi->memory_warp_bad_line == 2);
    free(gi);
    gi = load(dir, "memory_pack_card = 1025\n"); /* line 1 */
    CHECK(!gi->memory_pack_card_mib && gi->memory_warp_bad_line == 1);
    free(gi);
    gi = load(dir, "memory_pack_card = 0\n"
                   "memory_oom_wait = 121\n"); /* line 2 */
    CHECK(!gi->memory_oom_wait_s && gi->memory_warp_bad_line == 2);
    free(gi);
    gi = load(dir, "memory_pack_card_below = 96\n"
                   "memory_pack_card_below = 160\n");
    CHECK(gi->memory_pack_card_below_mib == 160 && !gi->memory_warp_bad_line);
    free(gi);
    gi = load(dir, "memory_pack_card_below = 0\n"
                   "memory_pack_card_below = 95\n"); /* line 2 */
    CHECK(!gi->memory_pack_card_below_mib && gi->memory_warp_bad_line == 2);
    free(gi);
    gi = load(dir, "shader_code_ahead = off\n");
    CHECK(!gi->shader_code_ahead && !gi->mem_bad_line);
    free(gi);
    gi = load(dir, "shader_code_ahead = on\n"
                   "shader_code_ahead = maybe\n"); /* line 2 */
    CHECK(gi->shader_code_ahead == 2 && gi->mem_bad_line == 2);
    free(gi);
    gi = load(dir, "gpu_queue_scratch_kib = 8\n");
    CHECK(gi->queue_scratch_kib == 8 && !gi->mem_bad_line);
    free(gi);
    gi = load(dir, "gpu_queue_scratch_kib = 128\n"
                   "gpu_queue_scratch_kib = 4\n"); /* line 2: below 8 */
    CHECK(gi->queue_scratch_kib == 128 && gi->mem_bad_line == 2);
    free(gi);
    gi = load(dir, "gpu_queue_scratch_kib = 0\n"
                   "gpu_queue_scratch_kib = 129\n"); /* line 2 */
    CHECK(!gi->queue_scratch_kib && gi->mem_bad_line == 2);
    free(gi);
    gi = load(dir, "shader_code_ahead = half\n");
    CHECK(gi->shader_code_ahead == 1 && !gi->mem_bad_line);
    free(gi);
    gi = load(dir, "shader_code_small = off\n");
    CHECK(!gi->shader_code_small && !gi->mem_bad_line);
    free(gi);
    gi = load(dir, "shader_code_small = on\n"
                   "shader_code_small = smaller\n"); /* line 2 */
    CHECK(gi->shader_code_small && gi->mem_bad_line == 2);
    free(gi);
    /* gpu_map_quick: off by default; on, and tight (on with the 512 KiB floor). */
    gi = load(dir, "title_id = 0x0123456789abcdef\n");
    CHECK(!gi->map_quick && !gi->map_quick_tight && !gi->mem_bad_line);
    free(gi);
    gi = load(dir, "gpu_map_quick = on\n");
    CHECK(gi->map_quick && !gi->map_quick_tight && !gi->mem_bad_line);
    free(gi);
    gi = load(dir, "gpu_map_quick = tight\n");
    CHECK(gi->map_quick && gi->map_quick_tight && !gi->mem_bad_line);
    free(gi);
    gi = load(dir, "gpu_map_quick = tight\n"
                   "gpu_map_quick = tighter\n"); /* line 2 */
    CHECK(!gi->map_quick && !gi->map_quick_tight && gi->mem_bad_line == 2);
    free(gi);
    gi = load(dir, "log_write_ms = 0\n"
                   "log_sync_ms = 120000\n");
    CHECK(!gi->log_write_ms && gi->log_sync_ms == 120000 && !gi->log_bad_line);
    free(gi);
    gi = load(dir, "log_write_ms = 30000\n"
                   "log_sync_ms = 0\n"
                   "log_write_ms = 30001\n" /* line 3: over the limit */
                   "log_sync_ms = soon\n");
    CHECK(gi->log_write_ms == 30000 && !gi->log_sync_ms && gi->log_bad_line == 3);
    free(gi);
    gi = load(dir, "memory_pack_card = 512\n");
    CHECK(gi->memory_pack_card_layout == 1 && !gi->memory_pack_card_read &&
          !gi->memory_pack_card_readahead && gi->memory_pack_card_warm);
    free(gi);
    gi = load(dir, "memory_pack_card_layout = scatter\n"
                   "memory_pack_card_read = page\n"
                   "memory_pack_card_warm = off\n"
                   "memory_pack_card_readahead = 15\n");
    CHECK(!gi->memory_pack_card_layout && gi->memory_pack_card_read == 1 &&
          gi->memory_pack_card_readahead == 15 && !gi->memory_pack_card_warm &&
          !gi->memory_warp_bad_line);
    free(gi);
    gi = load(dir, "memory_pack_card_layout = log\n"
                   "memory_pack_card_readahead = 16\n" /* line 2: too many */
                   "memory_pack_card_read = all\n");
    CHECK(gi->memory_pack_card_layout == 1 && !gi->memory_pack_card_readahead &&
          !gi->memory_pack_card_read && gi->memory_warp_bad_line == 2);
    free(gi);
    gi = load(dir, "memory_pack_card_layout = sequential\n");
    CHECK(gi->memory_pack_card_layout == 1 && gi->memory_warp_bad_line == 1);
    free(gi);
    gi = load(dir, "memory_pack_card = 512\n");
    CHECK(gi->texture_size_give_back && !gi->texture_size_give_back_bad_line);
    free(gi);
    gi = load(dir, "texture_size_give_back = off\n");
    CHECK(!gi->texture_size_give_back && !gi->texture_size_give_back_bad_line);
    free(gi);
    gi = load(dir, "texture_size_give_back = later\n");
    CHECK(gi->texture_size_give_back && gi->texture_size_give_back_bad_line == 1);
    free(gi);
    gi = load(dir, "memory_pack_card_warm = maybe\n");
    CHECK(gi->memory_pack_card_warm && gi->memory_warp_bad_line == 1);
    free(gi);
    gi = load(dir, "memory_pack_card_storage = auto\n");
    CHECK(gi->memory_pack_card_storage == 1 && !gi->memory_warp_bad_line);
    free(gi);
    gi = load(dir, "memory_pack_card_storage = cache\n"
                   "memory_pack_card_storage = emmc\n"); /* line 2 */
    CHECK(gi->memory_pack_card_storage == 2 && gi->memory_warp_bad_line == 2);
    free(gi);
    gi = load(dir, "memory_pack = on\n");
    CHECK(!gi->memory_pack_windows && !gi->memory_warp_bad_line);
    free(gi);
    gi = load(dir, "memory_pack_windows = on\n");
    CHECK(gi->memory_pack_windows && !gi->memory_warp_bad_line);
    free(gi);
    gi = load(dir, "memory_pack_windows = on\n"
                   "memory_pack_windows = off\n");
    CHECK(!gi->memory_pack_windows && !gi->memory_warp_bad_line);
    free(gi);
    gi = load(dir, "memory_pack_windows = on\n"
                   "memory_pack_windows = reap\n"); /* line 2 */
    CHECK(gi->memory_pack_windows && gi->memory_warp_bad_line == 2);
    free(gi);
    gi = load(dir, "memory_pack_card_piece_kib = 0\n");
    CHECK(!gi->memory_pack_card_piece_kib && !gi->memory_warp_bad_line);
    free(gi);
    gi = load(dir, "memory_pack_card_piece_kib = 2048\n"
                   "memory_pack_card_piece_kib = 64\n");
    CHECK(gi->memory_pack_card_piece_kib == 64 && !gi->memory_warp_bad_line);
    free(gi);
    gi = load(dir, "memory_pack_card_piece_kib = 256\n"
                   "memory_pack_card_piece_kib = 100\n"     /* line 2: not a step of 64 */
                   "memory_pack_card_piece_kib = 4096\n");
    CHECK(gi->memory_pack_card_piece_kib == 256 && gi->memory_warp_bad_line == 2);
    free(gi);
    {
        /* o2n/cardwhen.h */
        const uint64_t M = 1ull << 20;
        uint64_t to = 0;
        /* no limit: as before EVT175, loading or not */
        for (int fast = 0; fast < 2; fast++) {
            CHECK(o2n_card_when(2000 * M, 0, false, fast, &to) == O2N_CARD_AHEAD);
            CHECK(o2n_card_when(256 * M, 0, false, fast, &to) == O2N_CARD_AHEAD);
            CHECK(o2n_card_when(256 * M - 1, 0, false, fast, &to) == O2N_CARD_SHORT);
            CHECK(to == 384 * M);
        }
        /* in play: alone from the limit on */
        CHECK(o2n_card_when(160 * M, 160 * M, false, false, &to) == O2N_CARD_REST);
        CHECK(o2n_card_when(160 * M - 1, 160 * M, false, false, &to) == O2N_CARD_SHORT);
        CHECK(to == 224 * M);
        /* a scene that loads */
        CHECK(o2n_card_when(512 * M, 160 * M, false, true, &to) == O2N_CARD_REST);
        CHECK(o2n_card_when(511 * M, 160 * M, false, true, &to) == O2N_CARD_AHEAD);
        CHECK(o2n_card_when(255 * M, 160 * M, false, true, &to) == O2N_CARD_SHORT);
        CHECK(to == 384 * M);
        /* a map found no memory */
        CHECK(o2n_card_when(900 * M, 160 * M, true, false, &to) == O2N_CARD_SHORT);
        CHECK(to == 384 * M);
    }
    gi = load(dir, "memory_pack_burst = yes\n"); /* line 1 */
    CHECK(!gi->memory_pack_burst && gi->memory_warp_bad_line == 1);
    free(gi);
    gi = load(dir, "memory_pack_burst = urgent\n");
    CHECK(gi->memory_pack_burst == 2 && !gi->memory_warp_bad_line);
    free(gi);
    gi = load(dir, "memory_pack_burst = auto\n");
    CHECK(gi->memory_pack_burst == 3 && !gi->memory_warp_bad_line);
    free(gi);

    gi = load(dir, "gpu_compute_wait = on\n");
    CHECK(gi->compute_wait == O2N_COMPUTE_WAIT_ON && !gi->compute_wait_bad_line);
    free(gi);
    gi = load(dir, "gpu_compute_wait = on\n"
                   "gpu_compute_wait = alternate\n");
    CHECK(gi->compute_wait == O2N_COMPUTE_WAIT_ALTERNATE && !gi->compute_wait_bad_line);
    free(gi);
    gi = load(dir, "gpu_compute_wait = draws\n");
    CHECK(gi->compute_wait == O2N_COMPUTE_WAIT_DRAWS && !gi->compute_wait_bad_line);
    free(gi);
    gi = load(dir, "gpu_compute_wait = fog\n");
    CHECK(gi->compute_wait == O2N_COMPUTE_WAIT_FOG && !gi->compute_wait_bad_line);
    free(gi);
    gi = load(dir, "gpu_compute_wait = on\n"
                   "gpu_compute_wait = always\n"); /* line 2 */
    CHECK(gi->compute_wait == O2N_COMPUTE_WAIT_ON && gi->compute_wait_bad_line == 2);
    free(gi);

    gi = load(dir, "gpu_cond_wait = on\n");
    CHECK(gi->cond_wait == 1 && !gi->cond_wait_bad_line);
    free(gi);
    gi = load(dir, "gpu_cond_wait = on\n"
                   "gpu_cond_wait = off\n");
    CHECK(gi->cond_wait == 0 && !gi->cond_wait_bad_line);
    free(gi);
    gi = load(dir, "gpu_cond_wait = needed\n");
    CHECK(gi->cond_wait == O2N_COND_WAIT_NEEDED && !gi->cond_wait_bad_line);
    free(gi);
    gi = load(dir, "gpu_cond_wait = stores\n");
    CHECK(gi->cond_wait == O2N_COND_WAIT_STORES && !gi->cond_wait_bad_line);
    free(gi);
    gi = load(dir, "gpu_copy_sync = on\n");
    CHECK(gi->copy_sync == 1 && !gi->copy_sync_bad_line);
    free(gi);
    gi = load(dir, "gpu_copy_sync = on\n"
                   "gpu_copy_sync = fence\n"); /* line 2 */
    CHECK(gi->copy_sync == 1 && gi->copy_sync_bad_line == 2);
    free(gi);
    gi = load(dir, "gpu_light_cap = 6\n"
                   "gpu_light_cap = 4 alternate\n"
                   "gpu_draw_timing = on\n"
                   "gpu_bind_cache = alternate\n");
    CHECK(gi->light_cap == 4 && gi->light_cap_alternate && !gi->light_cap_bad_line);
    CHECK(gi->draw_timing == 1 && !gi->draw_timing_bad_line);
    CHECK(gi->bind_cache == O2N_BIND_CACHE_ALTERNATE && !gi->bind_cache_bad_line);
    free(gi);
    gi = load(dir, "gpu_light_cap = 64\n"
                   "gpu_draw_timing = off\n"
                   "gpu_draw_timing = always\n"); /* line 3 */
    CHECK(gi->light_cap == 64 && !gi->light_cap_alternate && !gi->light_cap_bad_line);
    CHECK(!gi->draw_timing && gi->draw_timing_bad_line == 3);
    free(gi);
    gi = load(dir, "gpu_light_cap = 5 alternate\n"
                   "gpu_light_cap = count\n");
    CHECK(gi->light_cap == O2N_LIGHT_CAP_COUNT && !gi->light_cap_alternate);
    free(gi);
    static const char *const k_bad[] = {"0", "65", "-1", "4alternat", "4 on", "on", "alternate",
                                        "4 alternate 2"};
    for (size_t i = 0; i < sizeof(k_bad) / sizeof(k_bad[0]); i++) {
        char text[64];
        snprintf(text, sizeof(text), "gpu_light_cap = off\ngpu_light_cap = %s\n", k_bad[i]);
        gi = load(dir, text);
        CHECK(!gi->light_cap && gi->light_cap_bad_line == 2);
        free(gi);
    }

    gi = load(dir, "gpu_depth_equal = lequal\n");
    CHECK(gi->depth_equal == 1 && !gi->depth_equal_bad_line);
    free(gi);
    gi = load(dir, "gpu_depth_equal = lequal\n"
                   "gpu_depth_equal = less\n"); /* line 2 */
    CHECK(gi->depth_equal == 1 && gi->depth_equal_bad_line == 2);
    free(gi);
    gi = load(dir, "gpu_cond_wait = on\n"
                   "gpu_cond_wait = wait\n"); /* line 2 */
    CHECK(gi->cond_wait == 1 && gi->cond_wait_bad_line == 2);
    free(gi);
    gi = load(dir, "gpu_mesh_cond_ind = on\n"
                   "gpu_mesh_cond_ind = sometimes\n"); /* line 2 */
    CHECK(gi->mesh_cond_ind == O2N_MESH_BATCH_ON && gi->mesh_cond_ind_bad_line == 2);
    free(gi);
    gi = load(dir, "gpu_mesh_empty_skip = alternate\n"
                   "gpu_mesh_empty_skip = never\n"); /* line 2 */
    CHECK(gi->mesh_empty == O2N_MESH_BATCH_ALTERNATE && gi->mesh_empty_bad_line == 2);
    free(gi);

    gi = load(dir, "title_id = 0x0123456789abcdef\n"
                   "gpu_trails = off\n"
                   "memory_backoff_ms = 2000\n"
                   "gpu_map_headroom_mib = 96\n"
                   "gpu_map_small_headroom_mib = 16\n"
                   "gpu_pool_share_kib = 512\n"
                   "memory_reserve_mib = 64\n"
                   "gpu_mesh_task_args = on\n"
                   "gpu_mesh_cond = on\n"
                   "gpu_black_watch = on\n"
                   "gpu_clear_known = probe\n"
                   "game_mode = handheld\n"
                   "gpu_data_invalidate = alternate\n"
                   "gpu_mesh_batch = alternate\n"
                   "gpu_mesh_batch_ind = on\n"
                   "gpu_mesh_cond_ind = alternate\n"
                   "gpu_mesh_empty_skip = on\n"
                   "gpu_mesh_batch_tasks = 1425c3bb047acd0b a5288d0a6c4971fd\n"
                   "gpu_mesh_batch_tasks = EFAA4FA6A80BA719\n"
                   "tex_bind_convert = on\n"
                   "gpu_mesh_light = alternate\n"
                   "gpu_mesh_hidden = on\n"
                   "gpu_mesh_hidden_shaders = fed302d791a4ba43\n"
                   "gpu_mesh_hidden_shaders = EB021183BF9B0092\n"
                   "gpu_mesh_indexed = on\n"
                   "gpu_mesh_cull = on\n");
    CHECK(gi->mesh_cull == 1);
    CHECK(gi->trails_off == 1);
    CHECK(gi->backoff_ms == 2000);
    CHECK(gi->headroom_set && gi->headroom_mib == 96);
    CHECK(gi->small_headroom_set && gi->small_headroom_mib == 16);
    CHECK(gi->pool_share_kib == 512);
    CHECK(gi->reserve_mib == 64);
    CHECK(gi->mesh_task_args == 1 && gi->mesh_indexed == 1 && gi->mesh_cond == 1);
    CHECK(gi->black_watch == 1 && gi->clear_known == O2N_CLEAR_KNOWN_PROBE);
    CHECK(gi->game_handheld == 1 && !gi->game_mode_bad_line);
    CHECK(!gi->watch_bad_line);
    CHECK(gi->data_invalidate == O2N_DATA_INVALIDATE_ALTERNATE && !gi->data_invalidate_bad_line);
    CHECK(gi->mesh_batch == O2N_MESH_BATCH_ALTERNATE && !gi->mesh_batch_bad_line);
    CHECK(gi->mesh_batch_ind == O2N_MESH_BATCH_ON && !gi->mesh_batch_ind_bad_line);
    CHECK(gi->mesh_cond_ind == O2N_MESH_BATCH_ALTERNATE && !gi->mesh_cond_ind_bad_line);
    CHECK(gi->mesh_empty == O2N_MESH_BATCH_ON && !gi->mesh_empty_bad_line);
    CHECK(gi->mesh_hidden == O2N_MESH_HIDDEN_ON && !gi->mesh_hidden_bad_line);
    CHECK(gi->tex_bind && !gi->tex_bind_bad_line);
    CHECK(gi->mesh_light == O2N_MESH_LIGHT_ALTERNATE && !gi->mesh_light_bad_line);
    CHECK(gi->mesh_hidden_n == 2 && gi->mesh_hidden_keys[0] == 0xfed302d791a4ba43ull &&
          gi->mesh_hidden_keys[1] == 0xeb021183bf9b0092ull);
    CHECK(gi->mesh_batch_ntasks == 3 && gi->mesh_batch_tasks[0] == 0x1425c3bb047acd0bull &&
          gi->mesh_batch_tasks[1] == 0xa5288d0a6c4971fdull &&
          gi->mesh_batch_tasks[2] == 0xefaa4fa6a80ba719ull);
    CHECK(!gi->trails_bad_line && !gi->backoff_bad_line && !gi->headroom_bad_line);
    CHECK(!gi->pool_share_bad_line && !gi->reserve_bad_line && !gi->mesh_bad_line);
    free(gi);

    /* The ends of each range, and a later line winning. */
    gi = load(dir, "gpu_pool_share_kib = 128\n"
                   "gpu_pool_share_kib = 4096\n"
                   "memory_reserve_mib = 256\n"
                   "gpu_mesh_indexed = on\n"
                   "gpu_mesh_indexed = off\n"
                   "gpu_trails = on\n");
    CHECK(gi->pool_share_kib == 4096 && gi->reserve_mib == 256);
    CHECK(gi->mesh_indexed == 0 && gi->trails_off == 0);
    CHECK(!gi->pool_share_bad_line && !gi->reserve_bad_line && !gi->mesh_bad_line);
    free(gi);

    gi = load(dir, "game_mode = handheld\n"
                   "game_mode = docked\n"); /* line 2 */
    CHECK(gi->game_handheld == 1 && gi->game_mode_bad_line == 2);
    free(gi);

    gi = load(dir, "gpu_fog_grid = alternate\n"
                   "gpu_queue_times = on\n");
    CHECK(gi->fog_grid == O2N_FOG_GRID_ALTERNATE && gi->fog_grid_alternate == 1);
    CHECK(gi->queue_times == 1 && !gi->queue_bad_line);
    free(gi);
    gi = load(dir, "gpu_fog_grid = alternate\n"
                   "gpu_fog_grid = 50\n"
                   "gpu_fog_grid = 90\n");
    CHECK(gi->fog_grid == 90 && !gi->fog_grid_alternate && !gi->queue_bad_line);
    free(gi);
    gi = load(dir, "gpu_fog_grid = 60\n"
                   "gpu_fog_grid = 49\n"     /* line 2 */
                   "gpu_fog_grid = 91\n"     /* line 3 */
                   "gpu_fog_grid = half\n"   /* line 4 */
                   "gpu_queue_times = 1\n"); /* line 5 */
    CHECK(gi->fog_grid == 60 && !gi->fog_grid_alternate && gi->queue_bad_line == 2);
    CHECK(!gi->queue_times);
    free(gi);
    gi = load(dir, "gpu_fog_light_half = on\n");
    CHECK(gi->fog_light_half == 1 && !gi->queue_bad_line);
    free(gi);
    gi = load(dir, "gpu_fog_light_half = quarter\n");
    CHECK(gi->fog_light_half == 2 && !gi->queue_bad_line);
    free(gi);
    gi = load(dir, "gpu_fog_light_half = 2\n");
    CHECK(!gi->fog_light_half && gi->queue_bad_line == 1);
    free(gi);
    /* gpu_skip: plain keys always, "@<option>" keys only while it is on. */
    gi = load(dir, "option = fog:game on Fog: Game's\n"
                   "option = fog:off off Fog: Off\n"
                   "gpu_skip = 1111111111111111 2222222222222222\n"
                   "gpu_skip = @fog:off 3333333333333333 4444444444444444\n");
    CHECK(gi->skip_n == 4 && !gi->skip_bad_line);
    CHECK(!gi->skip_opt[0] && !gi->skip_opt[1] && gi->skip_opt[2] == 2 && gi->skip_opt[3] == 2);
    CHECK(gi->skip[3] == 0x4444444444444444ull);
    {
        O2nConfig cfg;
        o2n_config_defaults(&cfg);
        CHECK(!o2n_option_on(gi, &cfg, gi->skip_opt[2] - 1u, NULL));
        CHECK(o2n_config_set_option(&cfg, "fog:off", true));
        CHECK(o2n_option_on(gi, &cfg, gi->skip_opt[2] - 1u, NULL));
    }
    free(gi);
    gi = load(dir, "gpu_skip = @fog:off 3333333333333333\n" /* line 1: not declared */
                   "option = fog:off off Fog: Off\n"
                   "gpu_skip = @fog:off\n");                /* line 3: no key */
    CHECK(gi->skip_bad_line == 1 && !gi->skip_n);
    free(gi);
    gi = load(dir, "option = fog:off off Fog: Off\n"
                   "gpu_skip = @fog:off\n"); /* line 2 */
    CHECK(gi->skip_bad_line == 2 && !gi->skip_n);
    free(gi);
    gi = load(dir, "gpu_flow_half = on\n");
    CHECK(gi->flow_half == 1 && !gi->queue_bad_line);
    free(gi);
    gi = load(dir, "gpu_flow_half = quarter\n");
    CHECK(gi->flow_half == 2 && !gi->queue_bad_line);
    free(gi);
    gi = load(dir, "gpu_flow_half = on\n"
                   "gpu_flow_half = 2\n" /* line 2 */
                   "gpu_flow_half = off\n");
    CHECK(!gi->flow_half && gi->queue_bad_line == 2);
    free(gi);
    gi = load(dir, "gpu_fog_grid = 60\n"
                   "gpu_fog_grid = off\n");
    CHECK(!gi->fog_grid && !gi->fog_grid_alternate && !gi->queue_bad_line);
    free(gi);

    gi = load(dir, "memory_pack = own\n"
                   "memory_pack = on\n"
                   "memory_pack_steady = 1024\n"
                   "memory_pack_steady = 768\n");
    CHECK(!gi->memory_pack_off && !gi->memory_pack_own && !gi->memory_pack_bad_line);
    CHECK(gi->memory_pack_steady_mib == 768 && !gi->memory_pack_steady_bad_line);
    free(gi);
    gi = load(dir, "memory_pack_steady = 512\n"
                   "memory_pack_steady = 1025\n"  /* line 2 */
                   "memory_pack_steady = some\n"  /* line 3 */
                   "memory_pack = both\n");       /* line 4 */
    CHECK(gi->memory_pack_steady_mib == 512 && gi->memory_pack_steady_bad_line == 2);
    CHECK(gi->memory_pack_bad_line == 4 && !gi->memory_pack_off && !gi->memory_pack_own);
    free(gi);

    /* The environment map's hook and how often its faces are drawn. */
#define CUBE "cube_faces = main+0x33d738 0x4b16014a w9 w8 w20 x19 the list of maps\n"
    gi = load(dir, CUBE "gpu_probe_every = 8\n"
                        "gpu_probe_every = 4 alternate\n");
    CHECK(gi->has_cube_faces && !gi->cube_faces_bad_line);
    CHECK(gi->cube_faces.offset == 0x33d738 && gi->cube_faces.old_word == 0x4b16014a);
    CHECK(strcmp(gi->cube_faces.module, "main") == 0);
    CHECK(strcmp(gi->cube_faces.note, "the list of maps") == 0);
    CHECK(gi->cube_faces_reg[0] == 9 && gi->cube_faces_reg[1] == 8);
    CHECK(gi->cube_faces_reg[2] == 20 && gi->cube_faces_reg[3] == 19);
    CHECK(gi->cube_every == 4 && gi->cube_alternate);
    free(gi);
    gi = load(dir, "gpu_probe_every = 60\n" CUBE); /* the order does not matter */
    CHECK(gi->cube_every == 60 && !gi->cube_alternate && !gi->cube_faces_bad_line);
    free(gi);
    gi = load(dir, "gpu_probe_every = 1\n"); /* as the game does it: no hook needed */
    CHECK(gi->cube_every == 1 && !gi->has_cube_faces && !gi->cube_faces_bad_line);
    free(gi);
    gi = load(dir, "game_mode = console\n"
                   "gpu_probe_every = 4\n"); /* line 2: no hook */
    CHECK(gi->cube_faces_bad_line == 2);
    free(gi);
    static const char *const k_cube_bad[] = {
        CUBE CUBE,
        CUBE "gpu_probe_every = 0\n",
        CUBE "gpu_probe_every = 61\n",
        CUBE "gpu_probe_every = 1 alternate\n",
        CUBE "gpu_probe_every = alternate\n",
        CUBE "gpu_probe_every = 4alternate\n",
        CUBE "gpu_probe_every = 4 alternate now\n",
        CUBE "gpu_probe_every = -4\n",
#define BAD "game_mode = console\ncube_faces = main+0x33d738 0x4b16014a "
        BAD "w9 w8 w20\n", /* the line without the list */
        BAD "w9 w8 w20 w19\n",
        BAD "w9 w8 w20 the list of maps\n",
        BAD "w9 w8 w20 x29\n",
        BAD "w9 w8 w20 x9\n",
        BAD "w9 w8 w20 x8\n",
        BAD "w9 w8 w20 x20\n",
        BAD "w9 w8 w20 x4294967296\n",
        BAD "w16 w8 w20 x19\n",
        BAD "w9 w29 w20 x19\n",
        BAD "w9 w9 w20 x19\n",
        BAD "w9 w8 w8 x19\n",
        BAD "x9 w8 w20 x19\n",
        "game_mode = console\ncube_faces = main+0x33d73a 0x4b16014a w9 w8 w20 x19\n",
#undef BAD
    };
    for (size_t i = 0; i < sizeof(k_cube_bad) / sizeof(k_cube_bad[0]); i++) {
        gi = load(dir, k_cube_bad[i]);
        if (gi->cube_faces_bad_line != 2) {
            printf("FAIL the bad environment map lines, case %u: line %u\n", (unsigned)i,
                   gi->cube_faces_bad_line);
            g_fail++;
        }
        free(gi);
    }

    gi = load(dir, "gpu_trails = mesh\n");
    CHECK(gi->trails_off == 2 && !gi->trails_bad_line);
    free(gi);

    gi = load(dir, "gpu_mesh_cull = on\n"
                   "gpu_mesh_cull = drop\n"); /* line 2 */
    CHECK(gi->mesh_cull == 1 && gi->mesh_bad_line == 2);
    free(gi);

    gi = load(dir, "gpu_map_buffer_headroom_mib = 32\n");
    CHECK(gi->buffer_headroom_mib == 32 && !gi->buffer_headroom_bad_line);
    CHECK(!gi->headroom_set && !gi->small_headroom_set);
    free(gi);
    gi = load(dir, "gpu_map_buffer_headroom_mib = 1024\n"
                   "gpu_map_buffer_headroom_mib = 0\n");
    CHECK(gi->buffer_headroom_mib == 0 && !gi->buffer_headroom_bad_line);
    free(gi);
    gi = load(dir, "gpu_map_buffer_headroom_mib = 16\n"
                   "gpu_map_buffer_headroom_mib = 1025\n"  /* line 2 */
                   "gpu_map_buffer_headroom_mib = lots\n"); /* line 3 */
    CHECK(gi->buffer_headroom_mib == 16 && gi->buffer_headroom_bad_line == 2);
    free(gi);

    /* Bad lines: the first one of each key is kept, the value left alone. */
    gi = load(dir, "gpu_pool_share_kib = 64\n"        /* line 1: under 128 */
                   "gpu_pool_share_kib = 1000\n"      /* line 2: not a power of two */
                   "memory_reserve_mib = 257\n"       /* line 3 */
                   "gpu_mesh_task_args = yes\n"       /* line 4 */
                   "gpu_mesh_indexed = 1\n"           /* line 5: the first bad mesh line is 4 */
                   "gpu_trails = maybe\n"             /* line 6 */
                   "memory_backoff_ms = 60001\n"      /* line 7 */
                   "gpu_map_headroom_mib = 1025\n");  /* line 8 */
    CHECK(gi->pool_share_bad_line == 1 && gi->pool_share_kib == 0);
    CHECK(gi->reserve_bad_line == 3 && gi->reserve_mib == 0);
    CHECK(gi->mesh_bad_line == 4 && !gi->mesh_task_args && !gi->mesh_indexed);
    CHECK(gi->trails_bad_line == 6 && gi->backoff_bad_line == 7 && gi->headroom_bad_line == 8);
    CHECK(!gi->headroom_set);
    free(gi);

    gi = load(dir, "gpu_pool_share_kib = 8192\n");
    CHECK(gi->pool_share_bad_line == 1);
    free(gi);
    gi = load(dir, "gpu_pool_share_kib = 0\n");
    CHECK(gi->pool_share_bad_line == 0 && gi->pool_share_kib == 0);
    free(gi);

    /* EVT168's two: gpu_readback_cached off without a line, caller_priority
       own (upstream v0.1.6's default), and a bad value keeps the last good one. */
    gi = load(dir, "gpu_trails = on\n");
    CHECK(!gi->readback_cached && !gi->readback_cached_bad_line);
    CHECK(gi->caller_prio_own == 1 && !gi->caller_prio_bad_line);
    free(gi);
    gi = load(dir, "gpu_readback_cached = on\n"
                   "caller_priority = own\n");
    CHECK(gi->readback_cached == 1 && !gi->readback_cached_bad_line);
    CHECK(gi->caller_prio_own == 1 && !gi->caller_prio_bad_line);
    free(gi);
    gi = load(dir, "gpu_readback_cached = on\n"
                   "gpu_readback_cached = cached\n" /* line 2 */
                   "caller_priority = own\n"
                   "caller_priority = current\n"
                   "caller_priority = 44\n"); /* line 5 */
    CHECK(gi->readback_cached == 1 && gi->readback_cached_bad_line == 2);
    CHECK(gi->caller_prio_own == 0 && gi->caller_prio_bad_line == 5);
    free(gi);

    /* gpu_barrier_l2: off by default; compute may name compute shaders, the
       other values none; the last good line holds after a bad one. */
    gi = load(dir, "gpu_trails = on\n");
    CHECK(gi->barrier_l2 == O2N_BARRIER_L2_OFF && !gi->barrier_l2_nkeys &&
          !gi->barrier_l2_bad_line);
    free(gi);
    gi = load(dir, "gpu_barrier_l2 = alternate\n");
    CHECK(gi->barrier_l2 == O2N_BARRIER_L2_ALTERNATE && !gi->barrier_l2_bad_line);
    free(gi);
    gi = load(dir, "gpu_barrier_l2 = compute\n");
    CHECK(gi->barrier_l2 == O2N_BARRIER_L2_COMPUTE && !gi->barrier_l2_nkeys &&
          !gi->barrier_l2_bad_line);
    free(gi);
    gi = load(dir, "gpu_barrier_l2 = compute c109d8aafce9a7f3 9BDBCA01D3EE6022\n");
    CHECK(gi->barrier_l2 == O2N_BARRIER_L2_COMPUTE && gi->barrier_l2_nkeys == 2 &&
          gi->barrier_l2_keys[0] == 0xc109d8aafce9a7f3ull &&
          gi->barrier_l2_keys[1] == 0x9bdbca01d3ee6022ull && !gi->barrier_l2_bad_line);
    free(gi);
    gi = load(dir, "gpu_barrier_l2 = compute c109d8aafce9a7f3\n"
                   "gpu_barrier_l2 = waits\n");
    CHECK(gi->barrier_l2 == O2N_BARRIER_L2_WAITS && !gi->barrier_l2_nkeys &&
          !gi->barrier_l2_bad_line);
    free(gi);
    gi = load(dir, "gpu_barrier_l2 = compute c109d8aafce9a7f3\n"
                   "gpu_barrier_l2 = waits c109d8aafce9a7f3\n" /* line 2 */
                   "gpu_barrier_l2 = compute c109d8aafce9a7f\n"
                   "gpu_barrier_l2 = computer\n"
                   "gpu_barrier_l2 = compute 1111111111111111 2222222222222222 3333333333333333 "
                   "4444444444444444 5555555555555555 6666666666666666 7777777777777777 "
                   "8888888888888888 9999999999999999\n");
    CHECK(gi->barrier_l2 == O2N_BARRIER_L2_COMPUTE && gi->barrier_l2_nkeys == 1 &&
          gi->barrier_l2_keys[0] == 0xc109d8aafce9a7f3ull && gi->barrier_l2_bad_line == 2);
    free(gi);
    gi = load(dir, "gpu_barrier_l2 = on c109d8aafce9a7f3\n");
    CHECK(gi->barrier_l2 == O2N_BARRIER_L2_OFF && gi->barrier_l2_bad_line == 1);
    free(gi);

    if (g_fail) {
        printf("config switches: %d checks failed\n", g_fail);
        return 1;
    }
    printf("config switches passed\n");
    fflush(stdout);
    return 0;
}
