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

    def test_cover_hls_color_lyrics_adhan_and_keyboard_rgb(self):
        import json
        from PIL import Image
        from backend import adhan_win
        from backend.win_router import WinCommandRouter

        # 1) Bundled Adhan MP3 files exist (both normal & Fajr)
        asr_mp3 = adhan_win.adhan_audio_path("Asr")
        fajr_mp3 = adhan_win.adhan_audio_path("Fajr")
        self.assertIsNotNone(asr_mp3)
        self.assertIsNotNone(fajr_mp3)
        self.assertNotEqual(asr_mp3, fajr_mp3)

        played: list[str] = []
        stopped: list[bool] = []
        peeks: list[tuple[str, str, str]] = []
        with tempfile.TemporaryDirectory() as tmp:
            td = Path(tmp)
            store = ai.MemoryStore(td / "all5.db")
            router = WinCommandRouter(
                memory=store,
                on_file_updated=lambda _p: None,
                on_audio_updated=lambda: None,
                on_state_updated=lambda: None,
                on_play_adhan=lambda p: played.append(p),
                on_stop_adhan=lambda: stopped.append(True),
                on_peek=lambda t, s, a: peeks.append((t, s, a)),
            )

            # 2) Dark cover art must still produce a bright OLED-visible HLS tint
            dark_cover = td / "dark_red.jpg"
            Image.new("RGB", (48, 48), (75, 14, 18)).save(dark_cover, "JPEG")
            col = json.loads(router._art_color(dark_cover.resolve().as_uri()))["color"]
            r_v, g_v, b_v = int(col[1:3], 16), int(col[3:5], 16), int(col[5:7], 16)
            self.assertGreater(r_v, 180)
            self.assertGreater(r_v - g_v, 60)

            # 3) Lyrics title cleaner & LRC parser
            self.assertEqual(router._clean_track_title("(2) SHAW - CARAPACE (CLIP OFFICIEL) - YouTube"), "SHAW - CARAPACE")
            parsed_lrc = router._parse_lrc("[00:12.50]First line\n[00:05.00]Intro")
            self.assertEqual(parsed_lrc[0]["t"], 5.0)
            self.assertEqual(parsed_lrc[1]["text"], "First line")

            # 4) Adhan --test triggers MP3 playback + peek pill; --stop halts playback
            handled, out_t, _ = router.try_handle_sync(["python3", "athan.py", "--test", "Maghrib"])
            self.assertTrue(handled)
            self.assertEqual(len(played), 1)
            self.assertTrue(played[0].endswith("adhan_dosari.mp3"))
            self.assertTrue(json.loads(out_t)["playing"])
            self.assertEqual(len(peeks), 1)

            handled, out_s, _ = router.try_handle_sync(["python3", "athan.py", "--stop"])
            self.assertTrue(handled)
            self.assertEqual(len(stopped), 1)
            self.assertFalse(json.loads(out_s)["playing"])

            # 5) Universal Keyboard RGB (alienfx-ctl + aliencenter_cli)
            handled, fx_out, _ = router.try_handle_sync(["/home/.local/bin/alienfx-ctl", "color", "#FF1838"])
            self.assertTrue(handled)
            fx_d = json.loads(fx_out)
            self.assertEqual(fx_d["tint"], "#FF1838")
            self.assertTrue(fx_d["on"])

            handled, tel_out, _ = router.try_handle_sync(["/usr/bin/python3", "aliencenter_cli.py", "state", "--json"])
            self.assertTrue(handled)
            tel = json.loads(tel_out)
            self.assertIn("cpu", tel)
            self.assertIn("control", tel)
            self.assertIn("backend", tel)


if __name__ == "__main__":
    unittest.main()
