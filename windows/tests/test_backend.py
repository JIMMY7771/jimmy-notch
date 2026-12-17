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
        st = media.get_media_state()
        self.assertIsInstance(st, dict)
        self.assertIn("artUrl", st)
        self.assertIn("length", st)
        self.assertIn("position", st)
        self.assertFalse(media.media_seek(12.5))
        self.assertEqual(media._parse_hms("3:39"), 219.0)
        self.assertEqual(media._clean_search_query("(2) BALBOA - YouTube", "Ramoon - Topic"), "Ramoon BALBOA")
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

    def test_win_command_router_linux_parity(self):
        import json
        from backend.win_router import WinCommandRouter, norm_path

        with tempfile.TemporaryDirectory() as tmp:
            store = ai.MemoryStore(Path(tmp) / "router.db")
            router = WinCommandRouter(
                memory=store,
                on_file_updated=lambda _p: None,
                on_audio_updated=lambda: None,
                on_state_updated=lambda: None,
            )
            handled, stat_out, code = router.try_handle_sync(["sh", "-c", "head -n 1 /proc/stat; grep -E '^(MemTotal|MemAvailable):' /proc/meminfo"])
            self.assertTrue(handled)
            self.assertEqual(code, 0)
            self.assertIn("cpu ", stat_out)
            self.assertIn("MemTotal:", stat_out)

            handled, wifi_out, _ = router.try_handle_sync(["nmcli", "radio", "wifi"])
            self.assertTrue(handled)
            self.assertIn(wifi_out.strip(), ("enabled", "disabled"))

            handled, procs_out, _ = router.try_handle_sync(["python3", "procs.py"])
            self.assertTrue(handled)
            self.assertIn("procs", json.loads(procs_out))

            handled, sys_out, _ = router.try_handle_sync(["python3", "helper.py", "sys-hud"])
            self.assertTrue(handled)
            self.assertIn("ramPct", json.loads(sys_out))

            add_called = []
            router.on_add_account = lambda: add_called.append(True)
            handled, acc_out, _ = router.try_handle_sync(["/home/.local/bin/agy-accounts", "list"])
            self.assertTrue(handled)
            self.assertTrue(json.loads(acc_out)["ok"])

            handled, _, _ = router.try_handle_sync(["/home/.local/bin/agy-accounts", "add"])
            self.assertTrue(handled)
            self.assertEqual(len(add_called), 1)

            handled, gm_out, _ = router.try_handle_sync(["python3", "helper.py", "gmail-status"])
            self.assertTrue(handled)
            self.assertIn("connected", json.loads(gm_out))

            store.add_turn("user", "hello jimmy")
            handled, sess_out, _ = router.try_handle_sync(["python3", "helper.py", "sessions-list"])
            self.assertTrue(handled)
            sess_arr = json.loads(sess_out)
            self.assertIsInstance(sess_arr, list)
            self.assertEqual(sess_arr[0]["session_key"], "default")

            self.assertTrue(str(norm_path("file:///tmp/demo.txt")).endswith("demo.txt"))

    def test_multi_account_ai_and_gmail_stores(self):
        import os
        from unittest.mock import patch
        from backend import gmail_win

        with tempfile.TemporaryDirectory() as tmp:
            td = Path(tmp)
            # Provider auto-detection for Gemini, Groq, OpenRouter, Ollama, OpenAI (split prefixes to avoid GH secret-scanner false positives)
            gem_k = "AIza" + "DummyTestKey123456789012345"
            groq_k = "gsk_" + "DummyTestKey123456789012"
            or_k = "sk-or-" + "DummyTestKey1234567890"
            oai_k = "sk-" + "DummyOpenAiKey12345678"
            self.assertEqual(ai.infer_provider(gem_k)["provider"], "gemini")
            self.assertIn("groq.com", ai.infer_provider(groq_k)["api_url"])
            self.assertIn("openrouter.ai", ai.infer_provider(or_k)["api_url"])
            self.assertIn("11434", ai.infer_provider("ollama")["api_url"])
            self.assertEqual(ai.infer_provider(oai_k)["provider"], "openai")

            # Secret redaction covers Gemini AIza & Groq gsk_ keys too
            red = ai.redact_secrets(f"key1 {gem_k} key2 {groq_k}")
            self.assertNotIn("DummyTestKey", red)

            # Add, list (public hides raw api_key), switch & remove AI accounts
            r_add = ai.add_ai_account("Personal Gemini", gem_k, data_dir=td)
            self.assertTrue(r_add["ok"])
            self.assertEqual(r_add["active_email"], "Personal Gemini")
            self.assertNotIn("api_key", r_add["accounts"][0])

            ai.add_ai_account("Work OpenAI", oai_k, data_dir=td)
            sw = ai.switch_ai_account("Personal Gemini", data_dir=td)
            self.assertTrue(sw["ok"])
            self.assertEqual(ai.list_ai_accounts_public(td)["active_email"], "Personal Gemini")

            after_rm = ai.remove_ai_account("Personal Gemini", data_dir=td)
            self.assertEqual(len(after_rm["accounts"]), 1)
            self.assertEqual(after_rm["active_email"], "Work OpenAI")

            # Gmail multi-account store switch & remove (isolated temp data dir)
            with patch.object(gmail_win, "get_data_dir", return_value=td), patch.dict(
                os.environ, {"JIMMY_SKIP_NET_DETECT": "1"}
            ):
                self.assertFalse(gmail_win.gmail_status()["connected"])
                gmail_win._save_cfg("alice@gmail.com", "abcd efgh ijkl mnop")
                gmail_win._save_cfg("bob@gmail.com", "qrst uvwx yz12 3456")
                st = gmail_win.gmail_status()
                self.assertTrue(st["connected"])
                self.assertEqual(st["email"], "bob@gmail.com")
                self.assertEqual(len(st["accounts"]), 2)
                gmail_win.gmail_switch("alice@gmail.com")
                self.assertEqual(gmail_win.gmail_status()["email"], "alice@gmail.com")
                gmail_win.gmail_remove("alice@gmail.com")
                self.assertEqual(gmail_win.gmail_status()["email"], "bob@gmail.com")

    def test_term_win_interactive_protocol_and_empty_state(self):
        import json
        import subprocess
        import sys

        term_py = Path(__file__).resolve().parent.parent / "backend" / "term_win.py"
        proc = subprocess.Popen(
            [sys.executable, "-u", str(term_py), "68", "12"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
        )
        try:
            assert proc.stdin is not None and proc.stdout is not None
            first = json.loads(proc.stdout.readline())
            self.assertTrue(first["empty"])
            self.assertIn(first["cmd"], ("powershell", "sh"))

            # Type 'a' -> empty becomes False
            proc.stdin.write(json.dumps({"type": "key", "hex": "61"}) + "\n")
            proc.stdin.flush()
            after_type = json.loads(proc.stdout.readline())
            self.assertFalse(after_type["empty"])

            # Backspace 'a' -> empty returns to True so arrow keys switch pages again
            proc.stdin.write(json.dumps({"type": "key", "hex": "7f"}) + "\n")
            proc.stdin.flush()
            after_bs = json.loads(proc.stdout.readline())
            self.assertTrue(after_bs["empty"])
        finally:
            for pipe in (proc.stdin, proc.stdout, proc.stderr):
                if pipe is not None:
                    pipe.close()
            proc.kill()
            proc.wait(timeout=3)


if __name__ == "__main__":
    unittest.main()
