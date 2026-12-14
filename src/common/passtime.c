/* GPU time by render-target set. See o2n/passtime.h. Portable; runs on the
   NVN service thread. */

#include "o2n/passtime.h"

#include <string.h>

void o2n_pt_init(O2nPassTable *t)
{
    memset(t, 0, sizeof(*t));
    t->e[O2N_PT_NONE].used = true;
    t->e[O2N_PT_OTHER].used = true;
}

static bool same(const O2nPassShape *a, const O2nPassShape *b)
{
    return a->w == b->w && a->h == b->h && a->cfmt == b->cfmt && a->dfmt == b->dfmt &&
           a->ncolor == b->ncolor && a->nth == b->nth && a->cs == b->cs;
}

static void fold(O2nPassEnt *into, const O2nPassEnt *e)
{
    into->ticks += e->ticks;
    into->binds += e->binds;
    into->draws += e->draws;
    into->dispatches += e->dispatches;
    into->groups += e->groups;
    into->barriers += e->barriers;
    into->clears += e->clears;
    into->copies += e->copies;
    for (uint32_t c = 0; c < O2N_PT_CTRS; c++) {
        into->ctr[c] += e->ctr[c];
    }
}

uint32_t o2n_pt_find(O2nPassTable *t, const O2nPassShape *s, uint64_t frame,
                     uint64_t keep_after)
{
    uint32_t free_i = 0, old_i = 0;
    for (uint32_t i = O2N_PT_OTHER + 1; i < O2N_PT_SHAPES; i++) {
        O2nPassEnt *e = &t->e[i];
        if (!e->used) {
            if (!free_i) {
                free_i = i;
            }
            continue;
        }
        if (same(&e->shape, s)) {
            e->last = frame;
            return i;
        }
        if (!old_i || e->last < t->e[old_i].last) {
            old_i = i;
        }
    }
    uint32_t i = free_i;
    if (!i && old_i && t->e[old_i].last < keep_after) {
        i = old_i;
        fold(&t->e[O2N_PT_OTHER], &t->e[i]);
    }
    if (!i) {
        t->e[O2N_PT_OTHER].last = frame;
        return O2N_PT_OTHER;
    }
    memset(&t->e[i], 0, sizeof(t->e[i]));
    t->e[i].used = true;
    t->e[i].shape = *s;
    t->e[i].last = frame;
    return i;
}

/* Misra-Gries: one more of `key` in the O2N_PT_PS counters. */
static void heavy_add(uint64_t *keys, uint64_t *n, uint64_t key)
{
    if (!key) {
        return;
    }
    uint32_t empty = O2N_PT_PS;
    for (uint32_t k = 0; k < O2N_PT_PS; k++) {
        if (n[k] && keys[k] == key) {
            n[k]++;
            return;
        }
        if (!n[k] && empty == O2N_PT_PS) {
            empty = k;
        }
    }
    if (empty < O2N_PT_PS) {
        keys[empty] = key;
        n[empty] = 1;
        return;
    }
    for (uint32_t k = 0; k < O2N_PT_PS; k++) {
        n[k]--;
    }
}

void o2n_pt_draw(O2nPassTable *t, uint32_t i, uint64_t key)
{
    if (i >= O2N_PT_SHAPES) {
        return;
    }
    O2nPassEnt *e = &t->e[i];
    e->draws++;
    heavy_add(e->ps_key, e->ps_n, key);
}

void o2n_pt_draw_vs(O2nPassTable *t, uint32_t i, uint64_t key)
{
    if (i >= O2N_PT_SHAPES) {
        return;
    }
    heavy_add(t->e[i].vs_key, t->e[i].vs_n, key);
}

void o2n_pt_dispatch(O2nPassTable *t, uint32_t i, uint64_t groups)
{
    if (i >= O2N_PT_SHAPES) {
        return;
    }
    t->e[i].dispatches++;
    t->e[i].groups += groups;
}

void o2n_pt_draw_vp(O2nPassTable *t, uint32_t i, uint32_t w, uint32_t h)
{
    if (i >= O2N_PT_SHAPES || !w || !h) {
        return;
    }
    O2nPassEnt *e = &t->e[i];
    uint64_t a = (uint64_t)w * h;
    if (!e->vp_min_w || a < (uint64_t)e->vp_min_w * e->vp_min_h) {
        e->vp_min_w = w;
        e->vp_min_h = h;
    }
    if (a > (uint64_t)e->vp_max_w * e->vp_max_h) {
        e->vp_max_w = w;
        e->vp_max_h = h;
    }
    if (e->shape.w) {
        uint64_t tenth = (uint64_t)w * 10u / e->shape.w;
        e->vp_hist[tenth < O2N_PT_VP_BUCKETS - 1u ? tenth : O2N_PT_VP_BUCKETS - 1u]++;
    }
}

bool o2n_pt_charge(O2nPassTable *t, const uint64_t *ts, const uint8_t *kind,
                   const uint8_t *shape, uint32_t n, const uint64_t *const *ctr,
                   uint64_t *busy, uint64_t *end, uint32_t *timed)
{
    *busy = *end = 0;
    *timed = 0;
    if (n && !ts[n - 1]) {
        return false; /* the GPU is not past the frame yet */
    }
    /* A submit is charged once its end is seen, and only with every
       timestamp written and in order. */
    static uint64_t add[O2N_PT_SHAPES], add_ctr[O2N_PT_SHAPES][O2N_PT_CTRS];
    memset(add, 0, sizeof(add));
    memset(add_ctr, 0, sizeof(add_ctr));
    uint64_t b = 0, e = 0;
    uint32_t tm = 0, from = 0;
    bool open = false, bad = false;
    for (uint32_t k = 0; k < n; k++) {
        if (kind[k] == O2N_PT_SUBMIT_START) {
            open = true; /* a submit left open before (a guarded fault) is dropped */
            bad = !ts[k];
            from = k;
            continue;
        }
        if (!open) {
            continue;
        }
        if (!ts[k] || ts[k] < ts[k - 1]) {
            bad = true;
        }
        if (kind[k] != O2N_PT_SUBMIT_END) {
            continue;
        }
        open = false;
        if (bad) {
            continue;
        }
        for (uint32_t j = from + 1; j <= k; j++) {
            if (shape[j] >= O2N_PT_SHAPES) {
                continue;
            }
            add[shape[j]] += ts[j] - ts[j - 1];
            for (uint32_t c = 0; ctr && c < O2N_PT_CTRS; c++) {
                if (ctr[c] && ctr[c][j] >= ctr[c][j - 1]) {
                    add_ctr[shape[j]][c] += ctr[c][j] - ctr[c][j - 1];
                }
            }
        }
        b += ts[k] - ts[from];
        e = ts[k];
        tm++;
    }
    for (uint32_t i = 0; i < O2N_PT_SHAPES; i++) {
        t->e[i].ticks += add[i];
        for (uint32_t c = 0; c < O2N_PT_CTRS; c++) {
            t->e[i].ctr[c] += add_ctr[i][c];
        }
    }
    *busy = b;
    *end = e;
    *timed = tm;
    return true;
}

void o2n_pt_gaps(const uint64_t *ts, const uint8_t *kind, const uint8_t *from, uint32_t n,
                 uint64_t *split, uint64_t *split_unshown, uint64_t *submit, uint64_t *first)
{
    *split = *split_unshown = *submit = *first = 0;
    for (uint32_t k = 0; k < n; k++) {
        if (kind[k] != O2N_PT_SUBMIT_START || !ts[k]) {
            continue;
        }
        if (!*first) {
            *first = ts[k];
        }
        if (!k || kind[k - 1] != O2N_PT_SUBMIT_END || !ts[k - 1] || ts[k] < ts[k - 1]) {
            continue;
        }
        uint32_t f = from[k] & ~O2N_PT_FROM_UNSHOWN;
        if (f == O2N_PT_FROM_SPLIT) {
            *split += ts[k] - ts[k - 1];
            if (from[k] & O2N_PT_FROM_UNSHOWN) {
                *split_unshown += ts[k] - ts[k - 1];
            }
        } else if (f == O2N_PT_FROM_SUBMIT) {
            *submit += ts[k] - ts[k - 1];
        }
    }
}

uint32_t o2n_pt_order(const O2nPassTable *t, uint8_t *order, uint32_t max)
{
    uint32_t n = 0;
    for (uint32_t i = 0; i < O2N_PT_SHAPES; i++) {
        if (!t->e[i].used || !t->e[i].ticks) {
            continue;
        }
        /* Insertion into the sorted list, cut at max. */
        uint32_t at = n < max ? n : max;
        while (at > 0 && t->e[order[at - 1]].ticks < t->e[i].ticks) {
            if (at < max) {
                order[at] = order[at - 1];
            }
            at--;
        }
        if (at < max) {
            order[at] = (uint8_t)i;
            if (n < max) {
                n++;
            }
        }
    }
    return n;
}

void o2n_pt_reset(O2nPassTable *t)
{
    for (uint32_t i = 0; i < O2N_PT_SHAPES; i++) {
        O2nPassEnt *e = &t->e[i];
        e->ticks = e->binds = e->draws = e->dispatches = e->barriers = 0;
        memset(e->ctr, 0, sizeof(e->ctr));
        e->clears = e->copies = 0;
        e->vp_min_w = e->vp_min_h = e->vp_max_w = e->vp_max_h = 0;
        memset(e->vp_hist, 0, sizeof(e->vp_hist));
        memset(e->ps_key, 0, sizeof(e->ps_key));
        memset(e->ps_n, 0, sizeof(e->ps_n));
        memset(e->vs_key, 0, sizeof(e->vs_key));
        memset(e->vs_n, 0, sizeof(e->vs_n));
        e->groups = 0;
    }
}

void o2n_dt_init(O2nDrawTable *t)
{
    memset(t, 0, sizeof(*t));
}

uint16_t o2n_dt_find(O2nDrawTable *t, uint8_t pass, bool mesh, uint64_t vs, uint64_t ps,
                     uint64_t frame)
{
    uint32_t free_i = O2N_DT_NONE;
    for (uint32_t i = 0; i < O2N_DT_ENTRIES; i++) {
        O2nDrawEnt *e = &t->e[i];
        if (!e->used) {
            if (free_i == O2N_DT_NONE) {
                free_i = i;
            }
            continue;
        }
        if (e->pass == pass && e->mesh == mesh && e->vs == vs && e->ps == ps) {
            e->last = frame;
            return (uint16_t)i;
        }
    }
    if (free_i == O2N_DT_NONE) {
        return O2N_DT_NONE;
    }
    O2nDrawEnt *e = &t->e[free_i];
    memset(e, 0, sizeof(*e));
    e->used = true;
    e->mesh = mesh;
    e->pass = pass;
    e->vs = vs;
    e->ps = ps;
    e->last = frame;
    return (uint16_t)free_i;
}

bool o2n_dt_charge(O2nDrawTable *t, const uint64_t *ts, const uint16_t *ent, const bool *start,
                   const bool *wait, uint32_t n, const uint64_t *const *ctr, uint64_t *busy)
{
    *busy = 0;
    if (!n || !ts[n - 1]) {
        return false;
    }
    uint64_t b = 0;
    uint32_t from = 0;
    for (uint32_t k = 0; k + 1 < n; k++) {
        if (start[k]) {
            from = k;
        }
        if (start[k + 1]) {
            if (ts[k] && ts[from] && ts[k] >= ts[from]) {
                b += ts[k] - ts[from]; /* the submit that ends at mark k */
            }
            continue; /* the gap between two submits */
        }
        uint16_t i = ent[k];
        if (i == O2N_DT_NONE || i >= O2N_DT_ENTRIES || !t->e[i].used) {
            continue;
        }
        if (!ts[k] || !ts[k + 1] || ts[k + 1] < ts[k]) {
            t->lost++;
            continue;
        }
        O2nDrawEnt *e = &t->e[i];
        e->ticks += ts[k + 1] - ts[k];
        e->draws++;
        if (wait && wait[k]) {
            e->waited++;
            e->wait_ticks += ts[k + 1] - ts[k];
        }
        for (uint32_t c = 0; ctr && c < O2N_DT_CTRS; c++) {
            if (ctr[c] && ctr[c][k + 1] >= ctr[c][k]) {
                e->ctr[c] += ctr[c][k + 1] - ctr[c][k];
            }
        }
    }
    if (ts[n - 1] && ts[from] && ts[n - 1] >= ts[from]) {
        b += ts[n - 1] - ts[from];
    }
    t->frames++;
    t->busy += b;
    *busy = b;
    return true;
}

uint32_t o2n_dt_order(const O2nDrawTable *t, uint16_t *order, uint32_t max)
{
    uint32_t n = 0;
    for (uint32_t i = 0; i < O2N_DT_ENTRIES; i++) {
        if (!t->e[i].used || !t->e[i].ticks) {
            continue;
        }
        uint32_t at = n < max ? n : max;
        while (at > 0 && t->e[order[at - 1]].ticks < t->e[i].ticks) {
            if (at < max) {
                order[at] = order[at - 1];
            }
            at--;
        }
        if (at < max) {
            order[at] = (uint16_t)i;
            if (n < max) {
                n++;
            }
        }
    }
    return n;
}

uint32_t o2n_dt_by_pass(const O2nDrawTable *t, O2nDrawPassSum out[256], uint64_t *all)
{
    uint32_t n = 0;
    *all = 0;
    for (uint32_t i = 0; i < O2N_DT_ENTRIES; i++) {
        const O2nDrawEnt *e = &t->e[i];
        if (!e->used || !e->ticks) {
            continue;
        }
        *all += e->ticks;
        uint32_t k = 0;
        while (k < n && out[k].pass != e->pass) {
            k++;
        }
        if (k == n) {
            memset(&out[n], 0, sizeof(out[n]));
            out[n++].pass = e->pass;
        }
        out[k].entries++;
        out[k].ticks += e->ticks;
        out[k].draws += e->draws;
        if (e->mesh) {
            out[k].mesh_ticks += e->ticks;
            out[k].mesh_draws += e->draws;
        } else {
            out[k].waited += e->waited;
            out[k].wait_ticks += e->wait_ticks;
        }
        for (uint32_t c = 0; c < O2N_DT_CTRS; c++) {
            out[k].ctr[c] += e->ctr[c];
        }
    }
    for (uint32_t i = 1; i < n; i++) { /* most ticks first */
        O2nDrawPassSum v = out[i];
        uint32_t j = i;
        while (j > 0 && out[j - 1].ticks < v.ticks) {
            out[j] = out[j - 1];
            j--;
        }
        out[j] = v;
    }
    return n;
}

void o2n_dt_reset(O2nDrawTable *t, uint64_t keep_after)
{
    for (uint32_t i = 0; i < O2N_DT_ENTRIES; i++) {
        O2nDrawEnt *e = &t->e[i];
        e->ticks = e->draws = e->waited = e->wait_ticks = 0;
        memset(e->ctr, 0, sizeof(e->ctr));
        if (e->used && e->last < keep_after) {
            e->used = false;
        }
    }
    t->frames = t->busy = t->lost = 0;
}
