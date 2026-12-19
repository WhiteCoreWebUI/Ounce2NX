#pragma once

/*
 * The GPU driver's memory for this process: the transfer memory nvdrv got
 * at its Initialize (gfx_service.c, 24 MiB). Every nvmap handle and every
 * GPU mapping of one takes some of it (about 1.5 KiB for a deko3d block:
 * one handle, its pitch mapping and the runtime's block-linear mapping).
 * When it is used up nvdrv answers 0x1000 (libnx: 0x235c) and the GPU
 * driver's side may stop, which takes the whole console down (EVT213: an
 * Atmosphere fatal screen after GetStatus read 0 KiB free; nvdrv never set
 * the 0x1000 error word the runtime waited for). So the runtime reads what
 * is free before each new handle or mapping (gfx_service.c wraps
 * nvMapCreate and nvAddressSpaceMap) and refuses it well before the end:
 * that texture or buffer is not drawn, the console stays up.
 * Portable: tested on the host.
 */

#include <stdbool.h>
#include <stdint.h>

/* Free bytes under which: textures share their window's block instead of
   a block of their own each (LOW); no new nvmap handle or GPU mapping is
   made (FLOOR); the game stops, as the Switch 1 SDK stops a game out of
   that memory, since something the runtime does not gate is using it up
   (STOP). The lowest free of EVT210c, which ran on, was 4.2 MiB. */
#define O2N_NV_LOW_BYTES (6u << 20)
#define O2N_NV_FLOOR_BYTES (3u << 20)
#define O2N_NV_STOP_BYTES (1u << 20)

enum {
    O2N_NV_ROOM_OK,
    O2N_NV_ROOM_LOW,
    O2N_NV_ROOM_REFUSE,
    O2N_NV_ROOM_STOP,
};

/* What free bytes of that memory allow; known false (GetStatus failed, or
   nvdrv is not up yet): OK. */
static inline int o2n_nv_room_level(bool known, uint64_t free_bytes)
{
    if (!known) {
        return O2N_NV_ROOM_OK;
    }
    if (free_bytes < O2N_NV_STOP_BYTES) {
        return O2N_NV_ROOM_STOP;
    }
    if (free_bytes < O2N_NV_FLOOR_BYTES) {
        return O2N_NV_ROOM_REFUSE;
    }
    return free_bytes < O2N_NV_LOW_BYTES ? O2N_NV_ROOM_LOW : O2N_NV_ROOM_OK;
}

/* Texture blocks whose last texture went, waiting for the GPU to be done
   with them (nvn_dk.c fine_unref, fine_reap): first in, first out, by the
   present each was queued at. One thread. */
#define O2N_FINEQ_MAX 4096u

typedef struct {
    void *range;   /* the caller's (nvn_dk.c NvnRange) */
    uint32_t slot; /* its pool */
    uint32_t gen;  /* the pool's range generation when it was queued */
    uint32_t at;   /* the present it was queued at */
    uint32_t ticket; /* the caller's, to tell this entry from an older one */
} O2nFineItem;

typedef struct {
    O2nFineItem e[O2N_FINEQ_MAX];
    uint32_t head, n;
} O2nFineQ;

/* False when the queue is full (the caller keeps the block). */
static inline bool o2n_fineq_push(O2nFineQ *q, const O2nFineItem *it)
{
    if (q->n >= O2N_FINEQ_MAX) {
        return false;
    }
    q->e[(q->head + q->n) % O2N_FINEQ_MAX] = *it;
    q->n++;
    return true;
}

/* The oldest item into *out and out of the queue, if it was queued at
   least age presents before now (now wraps); false otherwise. */
static inline bool o2n_fineq_pop_aged(O2nFineQ *q, uint32_t now, uint32_t age, O2nFineItem *out)
{
    if (!q->n || now - q->e[q->head].at < age) {
        return false;
    }
    *out = q->e[q->head];
    q->head = (q->head + 1) % O2N_FINEQ_MAX;
    q->n--;
    return true;
}
