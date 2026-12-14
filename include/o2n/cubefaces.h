#pragma once

/*
 * The environment map's faces (game.ini cube_faces and gpu_probe_every).
 *
 * Some games draw the scene around the camera again into a small cube map,
 * one face a frame, for reflections and ambient light. On this GPU a
 * 128x128 face costs as much as a pass of the main picture: its price is in
 * the draws and their vertices, not in its pixels. Games built on Nintendo's
 * agl library keep a list of maps being made and ask each frame how many
 * faces to draw of each one: a "faces a frame" byte (1, or 7 for a whole map
 * at once after a scene change) and, for each map, the faces drawn so far (0
 * to 6, 7 when its filtering is done too).
 *
 * A profile can hook the instruction that reads them (`cube_faces`). With
 * `gpu_probe_every = <n>` the runtime answers "no face this frame" in all
 * but every n-th frame: the game then sets up no camera and records no draw
 * for it, and its own count stays where it was, so the map goes on with the
 * same face later. Nothing is dropped from a list the game already made, and
 * a map is only used once it is whole, as before. Left as the game does it:
 *
 *  - a whole map at once (a scene change, a warp): 6 faces or more a frame;
 *  - the step after the last face (filtering), which has no scene draws;
 *  - the first two maps after a second without any (a scene that starts
 *    without the burst above), so a new place never waits for its light;
 *  - a face let through before that the game has not drawn yet: its answer
 *    stays, whichever of the two threads (the one that asks, the one that
 *    draws) is ahead.
 *
 * Every scene of the game can have a list of its own, and its threads take
 * the scenes in any order, so each list is followed by itself.
 *
 * Pure logic: the runtime feeds it each visit (game threads), the service
 * thread reads the counts. Host-tested (tests/cube_faces.c).
 */

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define O2N_CUBE_FACES 6u
#define O2N_CUBE_EVERY_MAX 60u
#define O2N_CUBE_UNITS 16u /* maps in a list; later ones stay as the game has them */
#define O2N_CUBE_LISTS 4u  /* lists in use at once; more stay as the game has them */
/* Without a face to draw for this long (ticks of the 19.2 MHz system
   counter: one second), the next maps are a new place's. */
#define O2N_CUBE_FRESH_TICKS 19200000ull
#define O2N_CUBE_FRESH_FACES (2u * O2N_CUBE_FACES)

typedef struct {
    uint64_t updates;  /* frames the game asked in: those with a map in the list */
    uint64_t pending;  /* of them with a face still to draw */
    uint64_t skipped;  /* of those, answered with none */
    uint64_t faces;    /* faces let through one by one */
    uint64_t bursts;   /* frames the game asked for whole maps in */
    uint64_t whole;    /* maps that got to their filtering step one by one */
    uint64_t fresh;    /* starts after a second without a face */
} O2nCubeCounts;

/* What is known of one of the game's lists (agl has one for each scene that
   makes environment maps). */
typedef struct {
    uint64_t list;      /* the game's list: its address; 0: none */
    uint64_t used;      /* tick of the last visit */
    uint64_t last_tick; /* of the last visit with a face to draw */
    uint32_t last_unit; /* the map asked about last */
    uint32_t since;     /* frames since the last one with a face */
    uint32_t free;      /* faces left at the game's own pace */
    bool take, waited;  /* this frame: faces pass; one had to wait */
    bool counted;       /* this frame is in n.pending */
    bool burst;         /* and in n.bursts */
    /* Per map: the count of faces drawn when the last one was let through,
       plus 1; 0 for none. While the count stands there, that one is not
       drawn yet. */
    uint8_t out[O2N_CUBE_UNITS];
} O2nCubeList;

typedef struct {
    uint32_t every; /* boot */
    uint32_t on;    /* the service thread turns it over with "alternate" */
    uint32_t busy;  /* a visit is under way: holds l and n (nobody waits for it) */
    O2nCubeList l[O2N_CUBE_LISTS];
    O2nCubeCounts n; /* of all lists */
} O2nCubeFaces;

/* Only the visit that holds busy writes; the service thread reads at any time. */
#define O2N_CUBE_ADD(c, f, by) __atomic_store_n(&(c)->n.f, (c)->n.f + (by), __ATOMIC_RELAXED)

static inline void o2n_cube_faces_init(O2nCubeFaces *c, uint32_t every)
{
    *c = (O2nCubeFaces){0};
    c->every = every ? every : 1;
    c->on = c->every > 1;
}

/* The state of the game's list at `list`. The place not visited for longest,
   and for a second at least, goes to a list not seen before. NULL when there
   is none (more lists in use than places): that list stays as the game has
   it. */
static inline O2nCubeList *o2n_cube_list(O2nCubeFaces *c, uint64_t list, uint64_t now)
{
    O2nCubeList *old = &c->l[0];
    for (uint32_t i = 0; i < O2N_CUBE_LISTS; i++) {
        O2nCubeList *l = &c->l[i];
        if (l->list == list) {
            l->used = now;
            return l;
        }
        old = l->used < old->used ? l : old;
    }
    if (now - old->used < O2N_CUBE_FRESH_TICKS) {
        return NULL;
    }
    /* One by one: a struct set at once becomes a memset, whose vector
       registers the probe's entry does not save for the game. */
    old->list = list;
    old->used = now;
    old->last_tick = 0;
    old->last_unit = UINT32_MAX; /* the first visit is a new frame */
    old->since = c->every;       /* whose face does not wait */
    old->free = 0;
    old->take = old->waited = old->counted = old->burst = false;
    for (uint32_t i = 0; i < O2N_CUBE_UNITS; i++) {
        old->out[i] = 0;
    }
    return old;
}

static inline uint32_t o2n_cube_visit(O2nCubeFaces *c, O2nCubeList *l, uint32_t unit, int32_t done,
                                      uint32_t count, uint64_t now)
{
    if (unit <= l->last_unit) { /* the list from its start again: a new frame */
        O2N_CUBE_ADD(c, updates, 1u);
        l->since += l->since < O2N_CUBE_EVERY_MAX;
        l->take = !__atomic_load_n(&c->on, __ATOMIC_RELAXED) || l->since >= c->every;
        l->waited = l->counted = l->burst = false;
    }
    l->last_unit = unit;
    if (unit >= O2N_CUBE_UNITS || !count) {
        return count;
    }
    if (done < 0 || done > (int32_t)O2N_CUBE_FACES) {
        l->out[unit] = 0;
        return count; /* nothing left of this map */
    }
    bool again = l->out[unit] == (uint32_t)done + 1u;
    if (done == (int32_t)O2N_CUBE_FACES) {
        if (!again) {
            O2N_CUBE_ADD(c, whole, 1u);
        }
        l->out[unit] = (uint8_t)(done + 1);
        return count;
    }
    if (!l->counted) {
        l->counted = true;
        O2N_CUBE_ADD(c, pending, 1u);
    }
    /* The first visit of a list starts a place too: last_tick is 0. */
    if (now - l->last_tick >= O2N_CUBE_FRESH_TICKS) {
        l->free = O2N_CUBE_FRESH_FACES;
        O2N_CUBE_ADD(c, fresh, 1u);
    }
    l->last_tick = now;
    if (again) {
        return count;
    }
    if (count >= O2N_CUBE_FACES) {
        l->since = 0;
        l->out[unit] = (uint8_t)(done + 1);
        if (!l->burst) {
            l->burst = true;
            O2N_CUBE_ADD(c, bursts, 1u);
        }
        return count;
    }
    if (!l->take && !l->free) {
        l->out[unit] = 0;
        if (!l->waited) {
            l->waited = true;
            O2N_CUBE_ADD(c, skipped, 1u);
        }
        return 0;
    }
    l->free -= l->free != 0;
    l->since = 0;
    l->out[unit] = (uint8_t)(done + 1);
    uint32_t left = O2N_CUBE_FACES - (uint32_t)done;
    O2N_CUBE_ADD(c, faces, count < left ? count : left);
    return count;
}

/* The game asks how many faces of map `unit` (its place in the list at
   `list`, rising within a frame) to draw now: `done` are drawn, it would draw
   `count` more. Returns the answer. `now`: the system counter.
   The game runs its scenes' updates on several threads. Two that ask in the
   same instant never wait for each other: the second goes on as the game has
   it, which at worst draws one face too many. */
static inline uint32_t o2n_cube_faces_ask(O2nCubeFaces *c, uint64_t list, uint32_t unit,
                                          int32_t done, uint32_t count, uint64_t now)
{
    if (!list || __atomic_exchange_n(&c->busy, 1u, __ATOMIC_ACQUIRE)) {
        return count;
    }
    O2nCubeList *l = o2n_cube_list(c, list, now);
    if (l) {
        count = o2n_cube_visit(c, l, unit, done, count, now);
    }
    __atomic_store_n(&c->busy, 0u, __ATOMIC_RELEASE);
    return count;
}

/* GPU time a face costs, from frames next to each other (service thread): a
   frame with faces against its neighbour without any, in hundredths of a
   millisecond a face. The mean of a window without its lowest and highest
   twentieth, so a load or a cut between two frames does not move it; not the
   middle value, because the faces of one map differ a lot (92 to 1115 draws
   in EVT166) and the sum is what counts. */
#define O2N_CUBE_COST_MIN (-1000)
#define O2N_CUBE_COST_STEP 5
#define O2N_CUBE_COST_BINS 800u /* -10 to 30 ms */
typedef struct {
    uint64_t no;    /* the frame noted last; 0: none */
    uint32_t faces; /* its faces */
    uint64_t us;    /* its GPU time */
    uint32_t pairs;
    uint16_t bin[O2N_CUBE_COST_BINS];
} O2nCubeCost;

static inline void o2n_cube_cost_note(O2nCubeCost *c, uint64_t no, uint32_t faces, uint64_t us)
{
    if (c->no && c->no + 1 == no && c->us && us && !faces != !c->faces) {
        int64_t d = faces ? (int64_t)us - (int64_t)c->us : (int64_t)c->us - (int64_t)us;
        int64_t v = d / 10 / (int64_t)(faces ? faces : c->faces);
        int64_t b = (v - O2N_CUBE_COST_MIN) / O2N_CUBE_COST_STEP;
        b = b < 0 ? 0 : b >= (int64_t)O2N_CUBE_COST_BINS ? (int64_t)O2N_CUBE_COST_BINS - 1 : b;
        c->bin[b] = (uint16_t)(c->bin[b] + (c->bin[b] < UINT16_MAX));
        c->pairs++;
    }
    c->no = no;
    c->faces = faces;
    c->us = us;
}

/* Hundredths of a millisecond a face (0 when not known), and a new window. */
static inline int32_t o2n_cube_cost_take(O2nCubeCost *c, uint32_t *pairs)
{
    /* The pairs in the order of their values: those from lo up to hi count. */
    uint32_t lo = c->pairs / 20u, hi = c->pairs - lo, seen = 0, n = 0;
    int64_t sum = 0;
    *pairs = c->pairs;
    for (uint32_t i = 0; i < O2N_CUBE_COST_BINS; i++) {
        uint32_t from = seen > lo ? seen : lo;
        seen += c->bin[i];
        uint32_t to = seen < hi ? seen : hi;
        if (to > from) {
            sum += (int64_t)(to - from) * (O2N_CUBE_COST_MIN + (int32_t)i * O2N_CUBE_COST_STEP);
            n += to - from;
        }
        c->bin[i] = 0;
    }
    c->pairs = 0;
    return n ? (int32_t)(sum / (int64_t)n) : 0;
}

/* Faces the game would have drawn by itself in `frames` frames with the
   counts d, in thousandths a frame: a map is its six faces and the frames the
   game takes between two maps (filtering, the exchange), which the window
   itself shows. Frames without a 3D scene count as such too and make the
   figure too low, never too high. 0 when no map got whole. */
static inline uint32_t o2n_cube_own_rate(const O2nCubeCounts *d, uint64_t frames)
{
    if (!d->whole || frames < d->pending) {
        return 0;
    }
    uint64_t between = (frames - d->pending) * 1000u / d->whole;
    return (uint32_t)(O2N_CUBE_FACES * 1000000ull / (O2N_CUBE_FACES * 1000u + between));
}
