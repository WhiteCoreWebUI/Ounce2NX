/*
 * Which compute dispatches of Zelda's low mist are left out (nvn_dk.c,
 * gpu_flow_half).
 *
 * Every frame the game moves a map of 512x512 cells around the player, the
 * mist that lies over the ground. Five dispatches make the map of its
 * velocity (the last velocity carried along and pushed by what moves in it;
 * its divergence; a pressure in two passes; the pressure taken off), then two
 * carry the mist along that velocity and shape it. The velocity changes
 * slowly and is never seen itself, so it can be made in every other frame, or
 * in one of four (EVT174; an even number, as maps may take turns): the
 * two that make the visible map run in every frame, with the camera's
 * movement of that frame in their constants.
 *
 * The choice is made at the first of the five and holds for the four after it,
 * which must come in their order on the same queue; anything else runs as the
 * game recorded it. A velocity is left out only in the frames right after one
 * that ran, so a map that has just been made never starts without one. Portable:
 * tested on
 * the host (tests/flow_half.c).
 */
#ifndef O2N_FLOWHALF_H
#define O2N_FLOWHALF_H

#include <stdbool.h>
#include <stdint.h>

#define O2N_FLOW_STEPS 5u
typedef struct {
    uint32_t every; /* one round of this many runs; 0 and 1 count as 2 */
    bool ran;       /* a round ran, the last at present `at` */
    uint32_t since; /* rounds left out since it */
    bool skip;      /* this round is left out */
    uint32_t next;  /* the step of this round that comes next, 0: none is open */
    uint32_t queue;
    uint64_t at;
    uint64_t rounds, left; /* since the last summary */
} O2nFlowHalf;

/* The dispatch's place in a round, 1 to O2N_FLOW_STEPS; 0: another shader. */
static inline uint32_t o2n_flow_step(uint64_t key)
{
    switch (key) {
    case 0x1c2548f4c2ad048aull: return 1; /* carried along, pushed */
    case 0x04942f42cae10d0full: return 2; /* divergence */
    case 0xf4a0f6e622caa08dull: return 3; /* pressure, along x */
    case 0x04dcc00044aadd02ull: return 4; /* and along y */
    case 0x69c96afef37c6010ull: return 5; /* velocity without it */
    default: return 0;
    }
}

/* Whether the dispatch of shader key on that queue is left out. */
static inline bool o2n_flow_skip(O2nFlowHalf *f, uint64_t key, uint32_t queue, uint64_t present)
{
    const uint32_t step = o2n_flow_step(key);
    if (!step) {
        return false;
    }
    if (step == 1) {
        /* A velocity older than `every` presents is not used again. */
        const uint32_t every = f->every > 2u ? f->every : 2u;
        f->skip = f->ran && f->since + 1u < every && present >= f->at && present - f->at <= every;
        f->since = f->skip ? f->since + 1u : 0;
        if (!f->skip) {
            f->ran = true;
            f->at = present;
        }
        f->queue = queue;
        f->next = 2;
        f->rounds++;
        f->left += f->skip;
        return f->skip;
    }
    if (step != f->next || queue != f->queue) {
        f->next = 0; /* not the round this knows */
        return false;
    }
    f->next = step < O2N_FLOW_STEPS ? step + 1 : 0;
    return f->skip;
}

#endif
