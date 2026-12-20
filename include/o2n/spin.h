#pragma once

/*
 * Spinlock usable from any thread, including game threads that have no libnx
 * thread state (libnx Mutex reads the owner handle from libnx's TLS block, so
 * it cannot be used there). After a short spin the waiter yields to any
 * thread; after O2N_SPIN_YIELDS yields it sleeps between tries
 * (o2n_spin_sleep). A yield did not let a lower-priority holder held to the
 * waiter's core run (MKW 1.0.0 run 228: a priority 50 thread
 * held to core 1 converting a texture under nvn.c's raw lock had 1 ms of CPU
 * in 10 s while a priority 46 thread spun 10 s for the lock, and the game
 * stopped presenting).
 */

#include <stdatomic.h>
#include <stdbool.h>

typedef struct {
    atomic_int v;
} O2nSpin;

#define O2N_SPIN_INIT {0}

#define O2N_SPIN_YIELDS 16

void o2n_spin_yield(void);
/* A short real sleep (100 us on the console): every thread may run. */
void o2n_spin_sleep(void);

static inline void o2n_spin_lock(O2nSpin *l)
{
    int n = 0, y = 0;
    while (atomic_exchange_explicit(&l->v, 1, memory_order_acquire)) {
        if (++n >= 64) {
            n = 0;
            if (y < O2N_SPIN_YIELDS) {
                y++;
                o2n_spin_yield();
            } else {
                o2n_spin_sleep();
            }
        }
    }
}

/* Takes the lock only if it is free; whether it did. */
static inline bool o2n_spin_trylock(O2nSpin *l)
{
    return !atomic_exchange_explicit(&l->v, 1, memory_order_acquire);
}

static inline void o2n_spin_unlock(O2nSpin *l)
{
    atomic_store_explicit(&l->v, 0, memory_order_release);
}
