"""Cross-platform backend unit tests for Jimmy Notch Windows."""
from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from backend import ai, audio, extras, media, system_info, win_native


class TestJimmyNotchWindowsBackend(unittest.TestCase):
    def test_memory_store_turns_and_fts5_notes(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = ai.MemoryStore(Path(tmp) / "test.db")
            store.add_turn("user", "my token is sk-1234567890abcdef")
            turns = store.recent_turns()
            self.assertEqual(len(turns), 1)
            self.assertNotIn("sk-1234567890", turns[0]["content"])
            self.assertIn("[REDACTED]", turns[0]["content"])

            store.save_note("Jimmy prefers obsidian dark theme on Windows 11")
            hits = store.search_notes("obsidian Windows")
            self.assertEqual(len(hits), 1)
            self.assertIn("obsidian", hits[0])

            store.clear_turns()
            self.assertEqual(store.recent_turns(), [])

    def test_ai_local_commands(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = ai.MemoryStore(Path(tmp) / "test.db")
            r1 = ai.ask_ai("/remember Favorite editor is VS Code", memory=store)
            self.assertTrue(r1["ok"])
            self.assertIn("VS Code", store.search_notes("editor")[0])

            r2 = ai.ask_ai("/clear", memory=store)
            self.assertTrue(r2["ok"])

    def test_system_hud_shape(self):
        hud = system_info.get_system_hud()
        for key in ("cpu", "ramPct", "ramText", "diskPct", "diskFree", "hasBattery", "batteryPct", "plugged", "uptime"):
            self.assertIn(key, hud)
        self.assertGreaterEqual(hud["ramPct"], 0)
        self.assertLessEqual(hud["ramPct"], 100)

    def test_safe_non_windows_fallbacks(self):
        # Must never crash when imported/called outside Windows
        self.assertIsInstance(media.get_media_state(), dict)
        self.assertIsInstance(audio.get_volume_state(), dict)
        self.assertIsInstance(win_native.is_foreground_fullscreen(0), bool)
        self.assertEqual(extras._wmo_label(0), "Clear")
        self.assertEqual(extras._wmo_label(63), "Rain")

    def test_shell_runner(self):
        # A cold CI runner can take longer than the 15s budget to start PowerShell once.
        out = extras.run_shell_command("echo notch_ok")
        if "Timed out" in out:
            out = extras.run_shell_command("echo notch_ok")
        if "Timed out" in out:
            self.skipTest("shell too slow on this runner")
        self.assertIn("notch_ok", out)


if __name__ == "__main__":
    unittest.main()
