"""Memory census lines: window blocks no live texture uses, texture_size levels kept mapped under
windows, and the GPU arena's budget (nvn_dk.c win_census, cut_log, arena_log)."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


def body(text, head):
    a = text.index(head)
    return text[a:text.index('\n}\n', a)]


class MemCensus(unittest.TestCase):
    def setUp(self):
        self.dk = (ROOT / 'src/runtime/nvn_dk.c').read_text(encoding='utf-8')

    def test_window_walk_on_the_service_thread_only(self):
        # Ranges are freed on the service thread (fine_free): only it walks them.
        self.assertIn('win_census_tick();', body(self.dk, 'static void present_reached('))
        log = body(self.dk, 'static void win_census_log(void)\n{')
        self.assertNotIn('ranges', log)
        self.assertIn('win_census_log();', body(self.dk, 'void o2n_nvn_mem_status(bool final)\n{'))
        self.assertIn('arena_log();', body(self.dk, 'void o2n_nvn_mem_status(bool final)\n{'))
        census = body(self.dk, 'static void win_census(uint64_t presents)\n{')
        # Counts only: nothing is freed, unmapped or destroyed.
        for word in ('free(', 'Destroy', 'drop', 'unmap'):
            self.assertNotIn(word, census)

    def test_window_counts(self):
        init = body(self.dk, 'static uint32_t tex_init(NvnCall *c)\n{')
        self.assertIn('h->wlead = (uint32_t)lead;', init)
        unref = body(self.dk, 'static void fine_unref(NvnTexHost *t)\n{')
        # The held levels go with the texture also when its pool went first.
        self.assertLess(unref.index('t->wlead'), unref.index('g_range_gen[t->pool - 1]'))
        # Window blocks are never queued to go: fine_queue keeps to texture blocks.
        self.assertIn('!e->fine', body(self.dk, 'static void fine_queue(uint32_t slot, NvnRange *e)\n{'))
        make = body(self.dk, 'static NvnRange *range_make(')
        self.assertIn('e->pinned = !tex && !fine;', make)
        self.assertIn('g_fine_pinned_n += e->fine;', make)


if __name__ == '__main__':
    unittest.main()
