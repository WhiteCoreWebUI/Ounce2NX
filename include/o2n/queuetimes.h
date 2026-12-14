/* Which queue had the GPU when, from timestamps on all of a game's queues
 * (nvn_dk.c, gpu_queue_times).
 *
 * The Switch 1 GPU runs one queue at a time and changes between those with
 * work every few milliseconds, in the middle of whatever they do. The time
 * between two timestamps of one queue therefore holds the other queues' turns
 * as well. Here the marks of all queues are put side by side, and each stretch
 * between two marks of a queue is split into the part that was its own and the
 * part the others had.
 *
 * Queue 1's marks are close together (a few draws), the others' far apart (a
 * group of dispatches can take several turns). So queue 1's stretches decide:
 *  - one with a mark of another queue inside held a turn of that queue (the GPU
 *    writes a mark only while it runs that queue);
 *  - one without is queue 1's own, however long a draw it was, unless it is as
 *    long as a whole turn (`turn`) and another queue had work: a dispatch that
 *    fills its queue's turn leaves no mark in it. That is a guess;
 *  - in both cases the other queue gets the time it had work in (inside a
 *    submit and not held at a wait): an upper bound, queue 1's own work in the
 *    same stretch cannot be told from it;
 *  - what is left of the other queues' stretches was theirs.
 *
 * Portable: it builds on the PC as is. All times are GPU ticks.
 */
#pragma once

#include <stdbool.h>
#include <stdint.h>

#define O2N_QT_QUEUES 4u
#define O2N_QT_MARKS 4096u

/* What the time up to a mark, since its queue's mark before, went to. */
typedef enum {
    O2N_QT_SUBMIT,    /* a submit starts: between two submits */
    O2N_QT_HELD,      /* a wait ends: held at it */
    O2N_QT_PASS,      /* a pass starts: the readback of the one before (diagnostic) */
    O2N_QT_PASS_END,  /* a pass ends: waiting for its work to finish */
    O2N_QT_COPY_WAIT, /* a run of copies starts: waiting for the work before it */
    O2N_QT_COPY_FENCE, /* a copy engine fence passed */
    O2N_QT_COPY,      /* a run of copies was sent */
    O2N_QT_CLEAR,
    O2N_QT_DRAW,
    O2N_QT_MESH,
    O2N_QT_COMPUTE,
    O2N_QT_BARRIER, /* a barrier of the game's passed: waiting for the work before it */
    O2N_QT_REST,    /* work before a wait or the end of a submit */
    O2N_QT_KINDS,
} O2nQtKind;

typedef struct {
    uint64_t key;  /* the first dispatch's shader; a wait: the event's address */
    uint32_t pass; /* O2N_QT_PASS_END: the pass */
    uint16_t n;    /* draws, clears or dispatches */
    uint16_t g[3]; /* the first dispatch's grid, 0 when indirect */
    uint8_t q, kind, effect;
} O2nQtLabel;

typedef struct {
    uint32_t n;    /* marks made; l and t are filled up to here */
    uint32_t lost; /* marks that did not fit */
    O2nQtLabel l[O2N_QT_MARKS];
    uint64_t t[O2N_QT_MARKS]; /* 0: the GPU did not reach it */
    /* o2n_qt_split: */
    uint32_t missed;
    uint64_t own[O2N_QT_MARKS];       /* of the stretch that ends at the mark */
    uint16_t at[O2N_QT_MARKS];        /* the reached marks, queue by queue, in order */
    uint32_t first[O2N_QT_QUEUES + 1]; /* where each queue's begin in at */
} O2nQt;

/* Whether the queue had work in the stretch that ends at a mark of kind k. */
static inline bool o2n_qt_busy(uint32_t k)
{
    return k != O2N_QT_SUBMIT && k != O2N_QT_HELD;
}

static inline uint64_t o2n_qt_overlap(uint64_t a0, uint64_t a1, uint64_t b0, uint64_t b1)
{
    const uint64_t lo = a0 > b0 ? a0 : b0, hi = a1 < b1 ? a1 : b1;
    return hi > lo ? hi - lo : 0;
}

/* The stretch that ends at entry k of at: false for its queue's first mark. */
static inline bool o2n_qt_stretch(const O2nQt *s, uint32_t k, uint64_t *t0, uint64_t *t1)
{
    const uint32_t m = s->at[k];
    if (k == s->first[s->l[m].q]) {
        return false;
    }
    *t0 = s->t[s->at[k - 1]];
    *t1 = s->t[m];
    return true;
}

/* The entry of at with queue q's first mark after time t (the queue's end if
   there is none). */
static inline uint32_t o2n_qt_after(const O2nQt *s, uint32_t q, uint64_t t)
{
    uint32_t lo = s->first[q], hi = s->first[q + 1];
    while (lo < hi) {
        const uint32_t mid = lo + (hi - lo) / 2u;
        if (s->t[s->at[mid]] > t) {
            hi = mid;
        } else {
            lo = mid + 1u;
        }
    }
    return lo;
}

/* How much of [t0, t1] the queues after the first had work in, added up by
   effect too (effect: NULL, or room for every label's effect). */
static inline uint64_t o2n_qt_others(const O2nQt *s, uint64_t t0, uint64_t t1, uint64_t *effect)
{
    uint64_t sum = 0;
    for (uint32_t q = 1; q < O2N_QT_QUEUES; q++) {
        for (uint32_t k = o2n_qt_after(s, q, t0); k < s->first[q + 1]; k++) {
            const O2nQtLabel *l = &s->l[s->at[k]];
            uint64_t b0, b1;
            if (!o2n_qt_stretch(s, k, &b0, &b1)) {
                continue;
            }
            if (b0 >= t1) {
                break;
            }
            if (!o2n_qt_busy(l->kind)) {
                continue;
            }
            const uint64_t v = o2n_qt_overlap(t0, t1, b0, b1);
            sum += v;
            if (effect) {
                effect[l->effect] += v;
            }
        }
    }
    return sum < t1 - t0 ? sum : t1 - t0;
}

/* Whether a queue after the first made a mark inside [t0, t1]: it had the GPU
   then. */
static inline bool o2n_qt_ran(const O2nQt *s, uint64_t t0, uint64_t t1)
{
    for (uint32_t q = 1; q < O2N_QT_QUEUES; q++) {
        const uint32_t k = o2n_qt_after(s, q, t0);
        if (k < s->first[q + 1] && s->t[s->at[k]] < t1) {
            return true;
        }
    }
    return false;
}

/* Fills at, first, missed and own. */
static inline void o2n_qt_split(O2nQt *s, uint64_t turn)
{
    uint32_t n = 0;
    s->missed = 0;
    for (uint32_t q = 0; q < O2N_QT_QUEUES; q++) {
        uint64_t prev = 0;
        s->first[q] = n;
        for (uint32_t m = 0; m < s->n; m++) {
            if (s->l[m].q != q) {
                continue;
            }
            s->own[m] = 0;
            if (!s->t[m]) {
                s->missed++;
                continue;
            }
            if (s->t[m] < prev) {
                s->t[m] = prev;
            }
            prev = s->t[m];
            s->at[n++] = (uint16_t)m;
        }
    }
    s->first[O2N_QT_QUEUES] = n;
    for (uint32_t k = 0; k < s->first[1]; k++) {
        const uint32_t m = s->at[k];
        uint64_t t0, t1;
        if (o2n_qt_stretch(s, k, &t0, &t1)) {
            const bool turns =
                o2n_qt_busy(s->l[m].kind) && (t1 - t0 >= turn || o2n_qt_ran(s, t0, t1));
            s->own[m] = t1 - t0 - (turns ? o2n_qt_others(s, t0, t1, 0) : 0);
        }
    }
    for (uint32_t k = s->first[1]; k < n; k++) {
        const uint32_t m = s->at[k];
        uint64_t t0, t1;
        if (!o2n_qt_stretch(s, k, &t0, &t1)) {
            continue;
        }
        uint64_t first = 0;
        for (uint32_t j = o2n_qt_after(s, 0, t0); j < s->first[1] && o2n_qt_busy(s->l[m].kind);
             j++) {
            uint64_t a0, a1;
            if (!o2n_qt_stretch(s, j, &a0, &a1)) {
                continue;
            }
            if (a0 >= t1) {
                break;
            }
            if (o2n_qt_busy(s->l[s->at[j]].kind) && s->own[s->at[j]] == a1 - a0) {
                first += o2n_qt_overlap(t0, t1, a0, a1);
            }
        }
        s->own[m] = t1 - t0 - (first < t1 - t0 ? first : t1 - t0);
    }
}
