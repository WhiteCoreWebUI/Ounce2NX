/* The environment map's faces (o2n/cubefaces.h) against a model of the game's
 * own code, written from its disassembly (update 1.2's main module):
 *  - update(): main+0x33d6a0, once a frame: for each map in the list, faces
 *    to draw = min(faces a frame, room left), the end stored at unit+441;
 *    the runtime's answer takes the place of "faces a frame" at +0x33d738;
 *  - draw(): main+0x268d10: draws the faces from unit+440 to the end, filters
 *    the map when the end is 7, then copies the end to unit+440;
 *  - control(): main+0x334390 and 0x32d860: a map that is whole gives its
 *    place to the other one; a reset asks for both and for all faces at once.
 * The draw code may run after the next frame's update (two threads), so both
 * orders are played. Run by tests/test_cube_faces.py. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "o2n/cubefaces.h"

static int g_fail;

#define CHECK(c)                                                                                   \
    do {                                                                                           \
        if (!(c)) {                                                                                \
            if (g_fail++ < 20) {                                                                   \
                printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #c);                                \
            }                                                                                      \
        }                                                                                          \
    } while (0)

#define FRAME_TICKS 1000000ull /* 52 ms of the 19.2 MHz counter */
#define LIST 0x1000ull

typedef struct {
    bool used;           /* a map is being made here */
    int cube;            /* which of the two */
    int8_t prev, end;    /* unit+440, +441 */
    bool filtered;       /* unit+416 */
} Unit;

typedef struct {
    Unit u[2];
    int units;           /* entries of the list */
    int room;            /* list+616 */
    uint8_t a_frame;     /* list+11 */
    int queue[2], nqueue; /* maps asked for and not yet in the list */
    int front;           /* the map in use */
    bool whole[2];
    int wait;            /* frames between a whole map and the next request */
    int burst;           /* frames left with all faces at once */
    /* What was drawn. */
    int next_face[2];    /* the face each map needs next */
    uint64_t faces, finishes, swaps, frames_with;
    uint32_t in_frame;   /* faces drawn in the last draw() */
    int last_cube, last_face; /* the last of them */
    uint32_t rnd;
} Game;

static uint32_t rnd(Game *g)
{
    g->rnd = g->rnd * 1103515245u + 12345u;
    return g->rnd >> 16;
}

static void request(Game *g, int cube)
{
    g->whole[cube] = false;
    g->queue[g->nqueue++] = cube;
}

static void reset(Game *g)
{
    /* ctl+60 = 0xff: both maps anew, all faces at once for one frame. */
    g->nqueue = 0;
    for (int i = 0; i < g->units; i++) {
        g->u[i] = (Unit){0};
    }
    g->next_face[0] = g->next_face[1] = 0;
    request(g, 0);
    request(g, 1);
    g->front = 1;
    g->burst = 1;
}

static void control(Game *g)
{
    g->a_frame = 1;
    if (g->burst) {
        g->burst--;
        g->a_frame = 7;
    }
    int next = g->front ^ 1;
    if (g->whole[next] && g->nqueue == 0) {
        bool busy = false;
        for (int i = 0; i < g->units; i++) {
            busy |= g->u[i].used;
        }
        if (!busy && g->wait-- <= 0) {
            g->front = next;
            g->swaps++;
            g->next_face[next ^ 1] = 0;
            request(g, next ^ 1);
            g->wait = 1;
        }
    }
}

/* One frame's question, with the runtime's answer when c is given. */
static void update(Game *g, O2nCubeFaces *c, uint64_t now)
{
    int used = 0;
    for (int i = 0; i < g->units; i++) {
        Unit *u = &g->u[i];
        if (!u->used) {
            if (!g->nqueue) {
                continue;
            }
            *u = (Unit){.used = true, .cube = g->queue[0]};
            g->queue[0] = g->queue[1];
            g->nqueue--;
        }
        uint32_t w9 = g->a_frame;
        int prev = u->prev;
        if (c) {
            w9 = o2n_cube_faces_ask(c, (uintptr_t)g, (uint32_t)i, prev, w9, now);
        }
        int left = g->room - used;
        int n = (int)w9 < left ? (int)w9 : left;
        int sum = n + prev, end = sum < 7 ? sum : 7, upto = sum < 6 ? sum : 6;
        u->end = (int8_t)end;
        used += end == prev ? 0 : upto - prev;
    }
}

static void draw(Game *g)
{
    g->in_frame = 0;
    for (int i = 0; i < g->units; i++) {
        Unit *u = &g->u[i];
        if (!u->used) {
            continue;
        }
        int to = u->end < 6 ? u->end : 6;
        for (int f = u->prev; f < to; f++) {
            CHECK(f == g->next_face[u->cube]); /* each face once, in order */
            g->next_face[u->cube]++;
            g->faces++;
            g->in_frame++;
            g->last_cube = u->cube;
            g->last_face = f;
        }
        if (u->end > 6 && !u->filtered) {
            CHECK(g->next_face[u->cube] == 6); /* filtered only when whole */
            u->filtered = true;
            g->finishes++;
        }
        u->prev = u->end;
        if (u->filtered) {
            g->whole[u->cube] = true;
            u->used = false; /* the entry is free for the next map */
            u->prev = u->end = 0;
        }
    }
    g->frames_with += g->in_frame != 0;
}

static Game start(int units, int room)
{
    Game g = {.units = units, .room = room, .rnd = 7};
    reset(&g);
    return g;
}

/* Frames of one run. late: the draw code of a frame runs after the next
   frame's update. */
static void run(Game *g, O2nCubeFaces *c, int frames, bool late, uint64_t *now)
{
    if (late) {
        control(g);
        update(g, c, *now);
    }
    for (int i = 0; i < frames; i++) {
        *now += FRAME_TICKS;
        control(g);
        update(g, c, *now);
        draw(g);
    }
    if (late) {
        draw(g);
    }
}

static void steady(void)
{
    printf("faces a frame, 6000 frames after the first 100:\n");
    for (int units = 1; units <= 2; units++) {
        for (int late = 0; late < 2; late++) {
            double own = 0;
            static const uint32_t k_every[] = {1, 2, 3, 4, 6, 8, 60};
            for (size_t e = 0; e < sizeof(k_every) / sizeof(k_every[0]); e++) {
                Game g = start(units, 6);
                O2nCubeFaces c;
                o2n_cube_faces_init(&c, k_every[e]);
                uint64_t now = 1ull << 40;
                run(&g, &c, 100, late, &now);
                O2nCubeCounts a = c.n;
                uint64_t faces = g.faces, swaps = g.swaps, most = 0;
                for (int i = 0; i < 6000; i++) {
                    run(&g, &c, 1, false, &now);
                    most = g.in_frame > most ? g.in_frame : most;
                }
                double per = (double)(g.faces - faces) / 6000;
                O2nCubeCounts d = {c.n.updates - a.updates, c.n.pending - a.pending,
                                   c.n.skipped - a.skipped, c.n.faces - a.faces,
                                   c.n.bursts - a.bursts,   c.n.whole - a.whole,
                                   c.n.fresh - a.fresh};
                if (e == 0) {
                    own = per;
                }
                printf("  list of %d, draw %s, 1 in %2u: %.3f (%5.1f frames a map), the game "
                       "alone by the counts %.3f\n",
                       units, late ? "a frame late" : "in step    ", k_every[e], per,
                       6000.0 / (double)(g.swaps - swaps), o2n_cube_own_rate(&d, 6000) / 1000.0);
                CHECK(most == 1 && d.updates <= 6000 && !d.bursts && !d.fresh);
                CHECK(per <= 1.0 / k_every[e] + 0.01);
                CHECK(g.swaps - swaps > 0);
                CHECK(d.faces == g.faces - faces);
                /* What the summary says the game draws by itself. */
                double said = o2n_cube_own_rate(&d, 6000) / 1000.0;
                CHECK(said > own - 0.04 && said < own + 0.04);
            }
        }
    }
}

/* Off (and 1 in 1): the same frames draw the same faces as without a hook. */
static void as_the_game(void)
{
    for (int late = 0; late < 2; late++) {
        Game a = start(2, 6), b = start(2, 6), d = start(2, 6);
        O2nCubeFaces off, one;
        o2n_cube_faces_init(&off, 4);
        off.on = 0;
        o2n_cube_faces_init(&one, 1);
        uint64_t now = 1ull << 40, t2 = now, t3 = now;
        for (int i = 0; i < 3000; i++) {
            if (i % 500 == 499) {
                reset(&a);
                reset(&b);
                reset(&d);
            }
            run(&a, NULL, 1, late && !i, &now);
            run(&b, &off, 1, late && !i, &t2);
            run(&d, &one, 1, late && !i, &t3);
            CHECK(a.faces == b.faces && a.finishes == b.finishes && a.swaps == b.swaps);
            CHECK(a.faces == d.faces && a.finishes == d.finishes && a.swaps == d.swaps);
        }
    }
}

/* A reset is drawn whole in its frame, and the second map of a new place at
   the game's pace; alternation and resets at any moment break no map. */
static void places(void)
{
    for (int room = 6; room <= 12; room += 6) {
        Game g = start(2, room), own = start(2, room);
        O2nCubeFaces c;
        o2n_cube_faces_init(&c, 8);
        uint64_t now = 1ull << 40, t2 = now;
        run(&own, NULL, 1, false, &t2);
        run(&g, &c, 1, false, &now);
        CHECK(g.in_frame == (uint32_t)room);
        run(&g, &c, 2000, false, &now);
        /* A warp: 3 s without a frame, then a reset. */
        now += 3 * 19200000ull;
        reset(&g);
        run(&g, &c, 1, false, &now);
        CHECK(g.in_frame == (uint32_t)room);
        reset(&own);
        g.wait = own.wait = 0;
        run(&own, NULL, 1, false, &t2);
        uint64_t s0 = g.swaps, s1 = own.swaps;
        uint32_t frames = 0, own_frames = 0;
        while (g.swaps < s0 + 2 && frames < 1000) {
            run(&g, &c, 1, false, &now);
            frames++;
        }
        while (own.swaps < s1 + 2 && own_frames < 1000) {
            run(&own, NULL, 1, false, &t2);
            own_frames++;
        }
        printf("  after a warp (room for %d faces a frame) the second map is in use after %u "
               "frames, the game alone takes %u\n", room, frames, own_frames);
        CHECK(frames == own_frames);
    }
    Game g = start(2, 6);
    O2nCubeFaces c;
    o2n_cube_faces_init(&c, 4);
    uint64_t now = 1ull << 40;
    for (int i = 0; i < 200000; i++) {
        uint32_t r = rnd(&g);
        if (r % 97 == 0) {
            c.on = !c.on;
        }
        if (r % 1009 == 0) {
            reset(&g);
        }
        if (r % 3001 == 0) {
            now += 30000000ull;
        }
        /* In step or a frame late, changing at any moment. */
        if (r & 1) {
            control(&g);
            update(&g, &c, now);
            draw(&g);
        } else {
            control(&g);
            update(&g, &c, now);
            control(&g);
            update(&g, &c, now + FRAME_TICKS);
            draw(&g);
            draw(&g);
        }
        now += 2 * FRAME_TICKS;
    }
    printf("  at random: %lu faces, %lu maps filtered, %lu in use\n", (unsigned long)g.faces,
           (unsigned long)g.finishes, (unsigned long)g.swaps);
    CHECK(g.finishes > 1000 && g.swaps > 1000);
}

/* Two frames' updates before their two draws (the drawing thread two frames
   behind, or a frame that draws nothing): the second answer must not take
   back the face the first one let through, or a map may never get whole. */
static void behind(void)
{
    for (uint32_t every = 2; every <= 8; every++) {
        Game g = start(2, 6);
        O2nCubeFaces c;
        o2n_cube_faces_init(&c, every);
        uint64_t now = 1ull << 40;
        uint64_t f0 = 0, s0 = 0;
        for (int i = 0; i < 2050; i++) {
            if (i == 50) {
                f0 = g.faces;
                s0 = g.swaps;
            }
            for (int k = 0; k < 2; k++) {
                now += FRAME_TICKS;
                control(&g);
                update(&g, &c, now);
            }
            draw(&g);
            draw(&g);
        }
        double per = (double)(g.faces - f0) / 4000;
        CHECK(g.swaps - s0 > 4000 / (6 * every + 24));
        CHECK(per <= 1.0 / every + 0.01);
    }
}

/* What a console run's log shows (EVT166, the black watch's lists of passes of
   64 draws or more; textures 645 and 646 are the two maps): at the start of
   the gameplay a whole map in present 1324, then faces 0, 1 and 2 of the
   other map in presents 1325 to 1327; later, standing still, the same two
   faces of one map (279 and 260, 289 and 257 draws) in presents 1801/1802,
   1865/1866 and 1993/1994, and in presents 2737, 2738, 2741, 2745 and 2746
   faces 0, 1 and 4 of one map and 0 and 1 of the other (449 and 450, 134 and
   134 draws): a map every 8 frames. */
static void as_in_the_log(void)
{
    static const struct {
        int at, faces, cube, face;
    } k_start[] = {{0, 6, 0, 5}, {1, 1, 1, 0}, {2, 1, 1, 1}, {3, 1, 1, 2}};
    static const struct {
        int at, cube, face; /* cube: 0 the map of the first line, 1 the other */
    } k_steady[] = {{0, 0, 0},  {1, 0, 1},   {4, 0, 4},   {8, 1, 0},  {9, 1, 1},
                    {64, 0, 0}, {65, 0, 1}, {192, 0, 0}, {193, 0, 1}};
    for (int hook = 0; hook < 2; hook++) {
        static struct {
            uint32_t n;
            int cube, face;
        } seen[2000];
        Game g = start(2, 6);
        O2nCubeFaces c;
        o2n_cube_faces_init(&c, 4);
        uint64_t now = 1ull << 40;
        for (int i = 0; i < 2000; i++) {
            run(&g, hook ? &c : NULL, 1, false, &now);
            seen[i].n = g.in_frame;
            seen[i].cube = g.last_cube;
            seen[i].face = g.last_face;
        }
        for (size_t k = 0; k < sizeof(k_start) / sizeof(k_start[0]); k++) {
            int i = k_start[k].at;
            CHECK(seen[i].n == (uint32_t)k_start[k].faces && seen[i].cube == k_start[k].cube &&
                  seen[i].face == k_start[k].face); /* the hook leaves these alone */
        }
        int t = 1000;
        while (seen[t].n != 1 || seen[t].face != 0) {
            t++;
        }
        uint32_t drawn = 0;
        for (size_t k = 0; k < sizeof(k_steady) / sizeof(k_steady[0]); k++) {
            int i = t + k_steady[k].at;
            bool same = seen[i].n == 1 && seen[i].face == k_steady[k].face &&
                        (seen[i].cube == seen[t].cube) == !k_steady[k].cube;
            drawn += seen[i].n;
            CHECK(hook || same);
        }
        if (hook) {
            printf("  of the 9 faces the log shows, %u are drawn with 1 in 4\n", drawn);
            CHECK(drawn < 5);
        }
    }
}

static void cost(void)
{
    /* 45 ms of other work, 3 ms of noise, a slow drift, a 6.6 ms face in one
       frame of 4 and a scene cut now and then. */
    static O2nCubeCost c;
    uint32_t s = 5, pairs;
    uint64_t base = 45000;
    for (uint64_t no = 1; no <= 600; no++) {
        s = s * 1103515245u + 12345u;
        if (no % 150 == 0) {
            base = 30000 + (s >> 8) % 30000;
        }
        uint32_t f = no % 4 == 0;
        o2n_cube_cost_note(&c, no, f, base + no * 5 + (s >> 16) % 3000 + f * 6600);
    }
    int32_t v = o2n_cube_cost_take(&c, &pairs);
    printf("  a 6.60 ms face reads %d.%02d ms from %u pairs of frames\n", v / 100, v % 100, pairs);
    CHECK(v > 610 && v < 710 && pairs > 250);
    CHECK(o2n_cube_cost_take(&c, &pairs) == 0 && !pairs); /* emptied */
    /* Frames not read (0 us), gaps in the numbers and equal neighbours give
       nothing; the far ends stay in the table. */
    o2n_cube_cost_note(&c, 10, 1, 0);
    o2n_cube_cost_note(&c, 11, 0, 5000);
    o2n_cube_cost_note(&c, 13, 1, 9000);
    o2n_cube_cost_note(&c, 14, 1, 9000);
    CHECK(!c.pairs);
    o2n_cube_cost_note(&c, 15, 0, 900000);
    o2n_cube_cost_note(&c, 16, 6, 9000000);
    CHECK(c.pairs == 2 && c.bin[0] == 1 && c.bin[O2N_CUBE_COST_BINS - 1] == 1);
}

/* Two scenes with a list of maps each (main+0x7996c takes them one after the
   other, on any thread): each gets its own share of the frames, in either
   order, and a map of one never waits for the other. */
static void scenes(void)
{
    for (uint32_t every = 2; every <= 8; every++) {
        Game a = start(2, 6), b = start(2, 6), alone = start(2, 6);
        O2nCubeFaces c, d;
        o2n_cube_faces_init(&c, every);
        o2n_cube_faces_init(&d, every);
        uint64_t now = 1ull << 40;
        uint64_t fa = 0, fb = 0, fo = 0;
        for (int i = 0; i < 6100; i++) {
            if (i == 100) {
                fa = a.faces;
                fb = b.faces;
                fo = alone.faces;
            }
            now += FRAME_TICKS;
            Game *two[2] = {i & 1 ? &a : &b, i & 1 ? &b : &a};
            for (int k = 0; k < 2; k++) {
                control(two[k]);
                update(two[k], &c, now);
                draw(two[k]);
            }
            control(&alone);
            update(&alone, &d, now);
            draw(&alone);
        }
        CHECK(a.faces - fa == alone.faces - fo && b.faces - fb == alone.faces - fo);
        CHECK(c.n.faces == 2 * d.n.faces && c.n.whole == 2 * d.n.whole);
    }
    /* More lists than places: the late ones are the game's own; a list not
       asked about for a second gives its place up, and starts anew. */
    O2nCubeFaces c;
    o2n_cube_faces_init(&c, 60);
    uint64_t now = 1ull << 40;
    for (uint32_t i = 0; i <= O2N_CUBE_LISTS; i++) {
        for (uint32_t k = 0; k < 200; k++) {
            uint32_t got = o2n_cube_faces_ask(&c, LIST + i, 0, (int32_t)(k % 6), 1, now);
            CHECK(i < O2N_CUBE_LISTS || got == 1);
        }
    }
    for (uint32_t i = 0; i < O2N_CUBE_LISTS; i++) {
        CHECK(c.l[i].list == LIST + i);
    }
    now += O2N_CUBE_FRESH_TICKS;
    CHECK(o2n_cube_faces_ask(&c, LIST + 1, 0, 2, 1, now) == 1);
    CHECK(o2n_cube_faces_ask(&c, LIST + O2N_CUBE_LISTS, 0, 2, 1, now) == 1);
    CHECK(c.l[0].list == LIST + O2N_CUBE_LISTS && c.l[1].list == LIST + 1);
    CHECK(c.l[0].free == O2N_CUBE_FRESH_FACES - 1);
    /* An address of 0 is no list; a visit under way on another thread is not
       waited for, and what it holds is left alone. */
    O2nCubeFaces was = c;
    CHECK(o2n_cube_faces_ask(&c, 0, 0, 2, 1, now) == 1);
    CHECK(!memcmp(&was, &c, sizeof(c)));
    c.busy = 1;
    CHECK(o2n_cube_faces_ask(&c, LIST + 1, 0, 3, 1, now) == 1);
    c.busy = 0;
    CHECK(!memcmp(&was, &c, sizeof(c)));
}

/* Faces that differ (one of six costs three times the others): the figure is
   their mean, so times the faces left out it is the time saved. */
static void cost_of_unlike_faces(void)
{
    static O2nCubeCost c;
    uint32_t s = 9, pairs;
    for (uint64_t no = 1; no <= 600; no++) {
        s = s * 1103515245u + 12345u;
        uint32_t f = no % 4 == 0;
        uint32_t us = !f ? 0 : (no / 4) % 6 == 3 ? 15000 : 5000;
        o2n_cube_cost_note(&c, no, f, 45000 + (s >> 16) % 2000 + us);
    }
    int32_t v = o2n_cube_cost_take(&c, &pairs);
    printf("  faces of 5 and 15 ms, 6.67 on average, read %d.%02d ms\n", v / 100, v % 100);
    CHECK(v > 600 && v < 720);
}

static void edges(void)
{
    O2nCubeFaces c;
    o2n_cube_faces_init(&c, 4);
    uint64_t now = 1ull << 40;
    /* Places past the table and values out of range go back as they came. */
    CHECK(o2n_cube_faces_ask(&c, LIST, 16, 2, 1, now) == 1);
    CHECK(o2n_cube_faces_ask(&c, LIST, 4000000000u, 2, 1, now) == 1);
    CHECK(o2n_cube_faces_ask(&c, LIST, 0, -1, 1, now) == 1);
    CHECK(o2n_cube_faces_ask(&c, LIST, 0, 7, 1, now) == 1);
    CHECK(o2n_cube_faces_ask(&c, LIST, 0, 3, 0, now) == 0);
    CHECK(c.n.faces == 0 && c.n.pending == 0);
    O2nCubeCounts none = {0};
    CHECK(o2n_cube_own_rate(&none, 600) == 0);
}

int main(void)
{
    steady();
    as_the_game();
    places();
    behind();
    as_in_the_log();
    cost();
    cost_of_unlike_faces();
    scenes();
    edges();
    if (g_fail) {
        printf("%d failed\n", g_fail);
        return 1;
    }
    printf("cube faces passed\n");
    return 0;
}
