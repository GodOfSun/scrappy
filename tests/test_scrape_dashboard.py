"""Dashboard event parser: v1 and v2 fixtures, consistent counts, no credential leakage.

Run: python -m unittest tests/test_scrape_dashboard.py  (from the scrappy folder)
"""
import importlib.util
import json
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "tests" / "fixtures" / "dashboard"
_spec = importlib.util.spec_from_file_location("scrape_dashboard", ROOT / "scripts" / "scrape_dashboard.py")
dashboard = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(dashboard)


def fixture(name):
    return json.loads((FIXTURES / name).read_text(encoding="utf-8"))


def rom_sum(counts):
    return sum(counts[k] for k in ("completed", "failed", "skipped", "cancelled", "pending"))


class NormalizeStateTest(unittest.TestCase):
    def test_optional_provider_status_preserves_legacy_payload(self):
        state = dashboard.normalize_state({"schema": 2, "provider_status": "igdb 1/1 active"})
        self.assertEqual(state["provider_status"], "igdb 1/1 active")
        self.assertNotIn("provider_status", dashboard.normalize_state(fixture("v1_generating.json")))

    def test_v1_running_still_renders(self):
        state = dashboard.normalize_state(fixture("v1_generating.json"))
        self.assertTrue(state["legacy"])
        self.assertEqual(state["status"], "running")
        self.assertEqual(state["mode"], "classic")
        self.assertEqual(state["gen_done"], 7)
        self.assertEqual(state["gen_total"], 12)
        counts = state["counts"]
        self.assertEqual(counts["total"], 12)
        self.assertEqual(counts["failed"], 1)
        self.assertEqual(counts["completed"], 6)
        self.assertEqual(counts["pending"], 5)
        self.assertEqual(rom_sum(counts), counts["total"])

    def test_platform_position(self):
        raw = fixture("v2_stopping.json")
        raw["platform_index"], raw["platform_count"] = 3, 16
        state = dashboard.normalize_state(raw)
        self.assertEqual((state["platform_index"], state["platform_count"]), (3, 16))
        # Older Scrappy (field absent) or garbage: 0/0, rendered as unknown.
        old = dashboard.normalize_state(fixture("v1_generating.json"))
        self.assertEqual((old["platform_index"], old["platform_count"]), (0, 0))
        raw["platform_index"] = "x"
        self.assertEqual(dashboard.normalize_state(raw)["platform_index"], 0)

    def test_v1_finished(self):
        state = dashboard.normalize_state(fixture("v1_finished.json"))
        self.assertTrue(state["finished"])
        self.assertEqual(state["status"], "finished")
        self.assertEqual(rom_sum(state["counts"]), 12)

    def test_v2_counts_and_recovery(self):
        raw = fixture("v2_stopping.json")
        state = dashboard.normalize_state(raw)
        self.assertFalse(state["legacy"])
        self.assertEqual(state["status"], "stopping")
        self.assertEqual(state["mode"], "consumer")
        self.assertEqual(state["counts"], raw["counts"])
        self.assertEqual(state["counts"]["publishing"], 2, "copies waiting for the publisher are reported")
        self.assertEqual(state["counts"]["fetch_batch"], 3, "ROMs in the active fetch batch are reported")
        self.assertEqual((state["counts"]["producers_active"], state["counts"]["producers"]), (2, 2),
                         "active/effective fetch producers are reported")
        self.assertEqual(state["recovery"], {"action": "resume", "resumed": 1})
        counts = state["counts"]
        self.assertEqual(rom_sum(counts), counts["total"])
        self.assertEqual(counts["cache_ready"], counts["downloaded"] + counts["cache_hits"])
        self.assertNotIn("finished", state, "a stopping run is never marked finished")
        # v1 fields keep their meaning for old clients.
        self.assertEqual(state["gen_done"], 4)
        self.assertEqual(state["failed"], raw["failed"])

    def test_no_credential_leakage(self):
        state = dashboard.normalize_state(fixture("v2_stopping.json"))
        dumped = json.dumps(state)
        self.assertNotIn("secret", dumped)
        self.assertNotIn("userCreds", dumped)
        self.assertNotIn("config", state)

    def test_hostile_values_are_sanitized(self):
        state = dashboard.normalize_state({"scraping": "yes", "schema": 2, "status": "<script>",
                                           "mode": "turbo", "counts": {"total": "-5", "failed": "x"},
                                           "failed": "not-a-list", "recovery": {"action": "rm -rf"}})
        self.assertFalse(state["scraping"])
        self.assertEqual(state["status"], "idle")
        self.assertEqual(state["mode"], "classic")
        self.assertEqual(state["counts"]["total"], 0)
        self.assertEqual(state["counts"]["failed"], 0)
        self.assertEqual(state["failed"], [])
        self.assertNotIn("recovery", state)

    def test_preparing_has_no_final_total(self):
        state = dashboard.normalize_state({"schema": 2, "scraping": True, "status": "preparing",
                                           "phase": "preparing", "platform": "Preparing: Loading cache",
                                           "game": "Discovered: 0 entries (total not known yet)"})
        self.assertEqual(state["status"], "preparing")
        self.assertTrue(state["scraping"])
        self.assertNotIn("finished", state)
        self.assertEqual(state["counts"]["total"], 0)
        self.assertIn("not known", state["game"])

    def test_empty_or_garbage(self):
        self.assertEqual(dashboard.normalize_state(None)["status"], "idle")
        self.assertEqual(dashboard.normalize_state([])["counts"]["total"], 0)


if __name__ == "__main__":
    unittest.main()
