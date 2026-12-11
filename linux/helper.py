#!/usr/bin/env python3
"""Jimmy Dynamic Notch — Modular CLI Entrypoint.
Delegates to jimmy_core/{config,db,ipc,proc,security,plugins,router,vision,media,voice,whatsapp,gmail,system,
projects,diagnostics,controls,notifications,personalization} and ~/.config/quickshell/jimmy/plugins/*.py.
"""
from __future__ import annotations

import argparse
import contextlib
import json
import sys
import tempfile
from pathlib import Path

# Ultra-fast path for art-color cache hits (~18ms vs ~640ms full import)
if len(sys.argv) == 3 and sys.argv[1] == "art-color":
    try:
        _cfile = Path("/tmp/jimmy_art_cache/colors.json")
        if _cfile.exists():
            _cmap = json.loads(_cfile.read_text(encoding="utf-8"))
            _hit = _cmap.get(sys.argv[2].strip())
            if _hit:
                sys.stdout.write(json.dumps({"color": _hit}) + "\n")
                sys.exit(0)
    except Exception:
        pass

from jimmy_core.config import (
    PLUGINS_DIR,
    POWER_FILE,
    PREFS_SCHEMA,
    emit,
    install_signal_handlers,
    redact_secrets,
)
from jimmy_core.db import (
    add_memory,
    edit_memory,
    ensure_migrated,
    export_memories,
    forget_memory,
    get_recent_conversation,
    get_router_metrics_summary,
    list_conversation_sessions,
    list_memories,
    log_event,
    query_audit,
    query_events,
    record_conversation_turn,
    search_memories,
)
from jimmy_core.diagnostics import (
    clear_timeline,
    format_command_center_text,
    get_command_center_snapshot,
    get_timeline,
)
from jimmy_core.ipc import (
    call_quickshell_ipc,
    cancel_watchdog,
    ensure_quickshell_connected,
    get_req_id,
    init_request_context,
    is_quickshell_ready,
)
from jimmy_core.media import cmd_art_color, cmd_lyrics, cmd_media_art, cmd_spotify, cmd_spotify_search, cmd_ytmusic_play, cmd_ytmusic_search, parse_lrc
from jimmy_core.personalization import (
    expand_user_shortcut,
    get_personalization,
    update_personalization,
)
from jimmy_core.plugins import dispatch_plugin, list_plugins, load_all_plugins, set_skill_enabled
from jimmy_core.proc import (
    acquire_singleton,
    cancel_task,
    list_running_tasks,
    register_task,
    release_singleton,
    unregister_task,
)
from jimmy_core.projects import diagnose_terminal_error, inspect_project, list_all_projects
from jimmy_core.router import (
    classify_intent,
    cmd_ask,
    cmd_cmd_do,
    needs_build_agent,
    select_best_agent_backend,
)
from jimmy_core.security import (
    check_dangerous_prompt,
    classify_prompt,
    create_backup,
    run_sandboxed,
    undo_last_operation,
    validate_command,
)
from jimmy_core.controls import apply_quick_setting, get_quick_settings_state
from jimmy_core.notifications import (
    clear_notifications,
    delete_notification,
    list_notifications,
    log_notification,
    mark_all_notifications_read,
    social_pin_set,
    social_pin_status,
    social_pin_verify,
)
from jimmy_core.system import (
    cmd_agents,
    cmd_claude_decide,
    cmd_cursor_watch,
    cmd_clean_do,
    cmd_clip_copy,
    cmd_clip_list,
    cmd_file_action,
    cmd_agent_sessions,
    cmd_focus_agent,
    cmd_resume_session,
    cmd_pdf,
    cmd_pins_add,
    cmd_pins_copy,
    cmd_pins_list,
    cmd_pins_paste,
    cmd_pins_remove,
    cmd_power_do,
    cmd_prefs_get,
    cmd_prefs_set,
    cmd_shelf_add,
    cmd_shelf_capture,
    cmd_shelf_clear,
    cmd_shelf_list,
    cmd_shelf_paste,
    cmd_shelf_remove,
    cmd_sys_hud,
    normalize_path,
    salat_text,
    stats_text,
)
from jimmy_core.vision import (
    capture_vision_context,
    cmd_context_grab,
    cmd_screen_grab,
    detect_active_project,
    get_privacy_config,
    update_privacy_config,
)
from jimmy_core.voice import (
    apply_flow_snippets,
    cmd_flow_toggle,
    cmd_paste,
    cmd_tts_say,
    cmd_tts_stop,
    cmd_voice_listen,
    cmd_voice_start,
    cmd_voice_stop,
    romanize_if_arabic,
)
from jimmy_core.gmail import gmail_login, gmail_poll_new, gmail_remove, gmail_reply, gmail_status, gmail_switch
from jimmy_core.agenda import agenda_add, agenda_del, agenda_list
from jimmy_core.whatsapp import (
    cmd_notif_reply,
    cmd_whatsapp_focus,
    load_whatsapp_api_config,
    social_chats,
    social_messages,
    social_rename,
    social_send,
    social_send_media,
    tg_bridge_login,
    tg_bridge_logout,
    tg_bridge_qr,
    tg_bridge_start,
    tg_bridge_status,
    tg_bridge_verify,
    wa_bridge_start,
    wa_bridge_status,
    remote_perm_notify,
)


@contextlib.contextmanager
def isolated_test_context():
    """Create an isolated test sandbox for database, backups, and activity log.
    Ensures production jimmy.db, backups, and logs remain completely untouched.
    """
    with tempfile.TemporaryDirectory(prefix="jimmy_selftest_") as td:
        tmp_dir = Path(td)
        tmp_db = tmp_dir / "test_isolated.db"
        tmp_backups = tmp_dir / "backups"
        tmp_backups.mkdir(parents=True, exist_ok=True)
        tmp_activity = tmp_dir / "activity.log"
        tmp_manifest = tmp_backups / "manifest.json"
        tmp_privacy = tmp_dir / "context_privacy.json"

        import jimmy_core.config as j_cfg
        import jimmy_core.db as j_db
        import jimmy_core.security as j_sec
        import jimmy_core.vision as j_vis

        orig_cfg_db, orig_cfg_bk, orig_cfg_mf, orig_cfg_act = (
            j_cfg.DB_FILE,
            j_cfg.BACKUPS_DIR,
            j_cfg.BACKUP_MANIFEST,
            j_cfg.ACTIVITY_FILE,
        )
        orig_db_db, orig_db_act, orig_db_mig = (
            j_db.DB_FILE,
            j_db.ACTIVITY_FILE,
            getattr(j_db, "_MIGRATED", False),
        )
        orig_sec_bk, orig_sec_mf = j_sec.BACKUPS_DIR, j_sec.BACKUP_MANIFEST
        orig_vis_priv = getattr(j_vis, "PRIVACY_CFG_FILE", None)

        try:
            j_cfg.DB_FILE = tmp_db
            j_cfg.BACKUPS_DIR = tmp_backups
            j_cfg.BACKUP_MANIFEST = tmp_manifest
            j_cfg.ACTIVITY_FILE = tmp_activity

            j_db.DB_FILE = tmp_db
            j_db.ACTIVITY_FILE = tmp_activity
            j_db._MIGRATED = False

            j_sec.BACKUPS_DIR = tmp_backups
            j_sec.BACKUP_MANIFEST = tmp_manifest

            if orig_vis_priv is not None:
                j_vis.PRIVACY_CFG_FILE = tmp_privacy

            yield tmp_dir
        finally:
            j_cfg.DB_FILE = orig_cfg_db
            j_cfg.BACKUPS_DIR = orig_cfg_bk
            j_cfg.BACKUP_MANIFEST = orig_cfg_mf
            j_cfg.ACTIVITY_FILE = orig_cfg_act

            j_db.DB_FILE = orig_db_db
            j_db.ACTIVITY_FILE = orig_db_act
            j_db._MIGRATED = orig_db_mig

            j_sec.BACKUPS_DIR = orig_sec_bk
            j_sec.BACKUP_MANIFEST = orig_sec_mf

            if orig_vis_priv is not None:
                j_vis.PRIVACY_CFG_FILE = orig_vis_priv


def run_self_tests():
    with isolated_test_context():
        # --- PHASE 1 TESTS (Modular Backend, IPC, Process Manager, 10-Point Security) ---
        ensure_migrated()
        plugins = list_plugins()
        assert len(plugins) >= 5, f"Expected >=5 plugins, got {len(plugins)}"
        for p in plugins:
            assert p["level"] in ("Safe", "Normal", "Sensitive", "Critical"), f"Unnormalized level: {p}"
        assert "reducedAnimation" in PREFS_SCHEMA
        res_math, p_math = dispatch_plugin("12 + 8 * 2 =")
        assert res_math == "12 + 8 * 2 = 28" and p_math and p_math.name == "math_fx"
        res_sqrt, _ = dispatch_plugin("sqrt(144)=")
        assert res_sqrt == "sqrt(144) = 12"
        res_mem, p_mem = dispatch_plugin("/memory")
        assert res_mem and p_mem and p_mem.name == "memory"
        res_prot, _ = dispatch_plugin("sedd hyprland")
        assert res_prot == "Protected system process: hyprland"

        rid = init_request_context("req_test_123", timeout_sec=10.0)
        assert rid == "req_test_123" and get_req_id() == "req_test_123"
        cancel_watchdog()

        assert acquire_singleton("self-test-lock", replace_existing=True) is True
        release_singleton("self-test-lock")
        register_task("task_test_1", "self-test", "unit test task")
        assert any(t["id"] == "task_test_1" for t in list_running_tasks())
        unregister_task("task_test_1")

        assert classify_prompt("salat")[0] == "Safe"
        assert classify_prompt("qad script")[0] == "Normal"
        assert classify_prompt("systemctl restart jimmy")[0] == "Sensitive"
        assert classify_prompt("dir rm -rf /tmp/foo")[0] == "Critical"
        v_safe = validate_command(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"])
        assert v_safe["allowlisted"] is True and v_safe["allowed"] is True
        v_crit = validate_command("sudo rm -rf /tmp/foo")
        assert v_crit["requires_confirm"] is True and v_crit["level"] == "Critical"
        assert check_dangerous_prompt("dir rm -rf /tmp/foo") is not None
        POWER_FILE.unlink(missing_ok=True)
        red = redact_secrets("Authorization: Bearer sk-1234567890abcdef12345678")
        assert "sk-1234567890" not in red and "REDACTED" in red

        with tempfile.TemporaryDirectory() as td:
            tf = Path(td) / "sample.txt"
            tf.write_text("original_v1", encoding="utf-8")
            bk = create_backup(tf, reason="unit-test")
            assert bk and Path(bk).exists()
            tf.write_text("modified_v2", encoding="utf-8")
            undo_res = undo_last_operation()
            assert undo_res["ok"] is True and tf.read_text(encoding="utf-8") == "original_v1"

        assert len(query_audit(limit=5)) >= 1
        sb = run_sandboxed(["python3", "-c", "print(6 * 7)"], timeout=5, allow_net=False)
        assert sb["ok"] is True and sb["stdout"] == "42"

        # --- PHASE 2 TESTS (Unified Router v2, Context Engine, Task Planner, Memory v2) ---
        assert classify_intent("salam labas")["intent"] == "chat"
        assert classify_intent("qad liya /tmp/test.py")["intent"] == "coding"
        assert classify_intent("chouf chacha")["intent"] == "vision"
        assert classify_intent("meteo khouribga lyoum")["intent"] == "research"
        assert classify_intent("hello", mode="translate")["intent"] == "translate"
        record_conversation_turn("test_sess", "user", "salam jimmy", engine="fast", model="gemini-3.8-flash-high")
        record_conversation_turn("test_sess", "assistant", "wa3alaykom salam", engine="opencode", model="claude-sonnet-4.6")
        conv = get_recent_conversation("test_sess", limit=2)
        assert len(conv) == 2 and conv[0]["engine"] == "fast" and conv[1]["engine"] == "opencode"
        # 10-turn conversation summary verification
        for i in range(10):
            record_conversation_turn("test_sess_10", "user" if i % 2 == 0 else "assistant", f"turn statement number {i}")
        conv10 = get_recent_conversation("test_sess_10", limit=10)
        assert len(conv10) == 10
        assert "total_requests" in get_router_metrics_summary(limit=3)

        proj_info = detect_active_project()
        assert isinstance(proj_info, dict) and "name" in proj_info
        priv_orig = get_privacy_config()
        update_privacy_config({"enabled": False})
        v_priv = capture_vision_context(include_screen=False, include_clipboard=False)
        assert v_priv.get("privacy_filtered") is True and v_priv.get("source") == "privacy-disabled"
        update_privacy_config({"enabled": priv_orig.get("enabled", True)})

        r_add1 = add_memory("Test fact phase2 alpha", category="project")
        r_add2 = add_memory("Test fact phase2 alpha", category="project")
        assert "deduplicated" in r_add2
        mems_proj = list_memories(limit=50, category="project", include_meta=True)
        test_row = next((m for m in mems_proj if "phase2 alpha" in m["fact"]), None)
        assert test_row is not None
        assert "Edited memory" in edit_memory(test_row["id"], "Test fact phase2 beta updated")
        with tempfile.TemporaryDirectory() as td:
            exp_res = export_memories(str(Path(td) / "mem_export.json"))
            assert exp_res["ok"] is True and Path(exp_res["path"]).exists()
        assert "Deleted memory" in forget_memory(f"#{test_row['id']}")

        # --- PHASE 3 TESTS (Skills Toggle, Proactive Intelligence, Project Awareness, KB, Automations) ---
        assert set_skill_enabled("math_fx", False)["ok"] is True
        assert dispatch_plugin("2 + 2 =")[0] is None
        assert set_skill_enabled("math_fx", True)["ok"] is True
        assert dispatch_plugin("2 + 2 =")[0] == "2 + 2 = 4"

        all_projs = list_all_projects()
        assert isinstance(all_projs, list)
        if all_projs:
            p_insp = inspect_project(all_projs[0]["name"])
            assert p_insp.get("found") is True
        assert "pip install" in diagnose_terminal_error("ModuleNotFoundError: No module named 'rich'")

        # SQLite WAL Checkpoint Manager
        from jimmy_core.db import checkpoint_db
        cp_res = checkpoint_db("PASSIVE")
        assert cp_res["ok"] is True

        cc = get_command_center_snapshot()
        assert "router" in cc and "memory" in cc
        tl = get_timeline(limit=10)
        assert isinstance(tl, list) and len(tl) >= 1

        assert expand_user_shortcut("/gs") == "/project status"
        assert get_personalization()["language"] in ("darija", "english", "french")

        qs_st = get_quick_settings_state()
        assert "sinks" in qs_st and "bt" in qs_st

        print("helper.py self-tests OK")


def cmd_chime(kind: str = "complete"):
    from jimmy_core.config import PREFS_FILE, validate_prefs
    prefs = {}
    if PREFS_FILE.exists():
        try:
            prefs = json.loads(PREFS_FILE.read_text(encoding="utf-8"))
        except Exception:
            prefs = {}
    prefs = validate_prefs(prefs)
    if prefs.get("notifMuted") or int(prefs.get("notifVolume", 35)) <= 0:
        sys.stdout.write(json.dumps({"ok": True, "muted": True}) + "\n")
        return
    vol = max(0.01, min(1.0, int(prefs.get("notifVolume", 35)) / 100.0))

    sdir = DATA_DIR / "sounds"
    k = (kind or "complete").lower()
    wav_map = {
        "email": "rebound.wav", "gmail": "rebound.wav", "mail": "rebound.wav", "rebound": "rebound.wav",
        "permission": "rebound.wav", "perm": "rebound.wav",
        "charge": "droplet.wav", "droplet": "droplet.wav",
        "error": "pulse.wav", "warning": "pulse.wav", "warn": "pulse.wav", "lowbat": "pulse.wav", "pulse": "pulse.wav",
        "whatsapp": "tritone.wav", "telegram": "tritone.wav", "tritone": "tritone.wav", "message": "tritone.wav", "notif": "tritone.wav",
        "complete": "cheers.wav", "done": "cheers.wav", "ai_done": "cheers.wav", "cheers": "cheers.wav",
    }
    wav = sdir / wav_map.get(k, "cheers.wav")
    try:
        if wav.exists():
            subprocess.run(["pw-play", "--media-role", "Notification", "--volume", f"{vol:.2f}", str(wav)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=3)
        else:
            subprocess.run(["canberra-gtk-play", "-i", "complete"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2)
    except Exception:
        pass
    sys.stdout.write(json.dumps({"ok": True, "sound": wav.name, "volume": round(vol, 2)}) + "\n")


def main():
    install_signal_handlers()
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)

    pa = sub.add_parser("ask")
    pa.add_argument("--req-id", default="")
    pa.add_argument("--timeout", type=float, default=120.0)
    pa.add_argument("--mode", default="ask", choices=["ask", "translate"])
    pa.add_argument("--engine", default="auto", choices=["auto", "opencode", "agy", "dsh", "fast", "local", "fcc"])
    pa.add_argument("--session", default="")
    pa.add_argument("--session-key", default="")
    pa.add_argument("--history", default="")
    pa.add_argument("--model", default="gemini-4-hydrogen-high")
    pa.add_argument("--oc-model", default="")
    pa.add_argument("--agy-model", default="gemini-4-hydrogen-high")
    pa.add_argument("--image", default="")
    pa.add_argument("--target", default="English")
    pa.add_argument("prompt", nargs="+")

    pl = sub.add_parser("lyrics")
    pl.add_argument("--title", default="")
    pl.add_argument("--artist", default="")
    pl.add_argument("--album", default="")
    pl.add_argument("--duration", default="0")

    pac = sub.add_parser("art-color")
    pac.add_argument("url")

    pma = sub.add_parser("media-art")
    pma.add_argument("title")
    pma.add_argument("--artist", default="")
    pma.add_argument("--url", default="")

    sub.add_parser("shelf-list")
    ps_add = sub.add_parser("shelf-add")
    ps_add.add_argument("paths", nargs="+")
    sub.add_parser("shelf-paste")
    ps_rm = sub.add_parser("shelf-remove")
    ps_rm.add_argument("path")
    sub.add_parser("shelf-clear")
    ps_cap = sub.add_parser("shelf-capture")
    ps_cap.add_argument("mode", choices=["snap", "ocr"])
    sub.add_parser("sys-hud")
    sub.add_parser("cursor-watch")

    sub.add_parser("clip-list")
    pc_cp = sub.add_parser("clip-copy")
    pc_cp.add_argument("id")

    sub.add_parser("agents")
    psp = sub.add_parser("spotify")
    psp.add_argument("action", nargs="?", default="status")
    psp.add_argument("rest", nargs="*")
    pss = sub.add_parser("spotify-search")
    pss.add_argument("query", nargs="+")
    pyms = sub.add_parser("ytmusic-search")
    pyms.add_argument("query", nargs="+")
    pymp = sub.add_parser("ytmusic-play")
    pymp.add_argument("target")
    pymp.add_argument("--title", default="")
    pymp.add_argument("--artist", default="")
    pymp.add_argument("--art", default="")

    sub.add_parser("voice-start")
    sub.add_parser("voice-stop")
    sub.add_parser("voice-listen")
    sub.add_parser("flow-toggle")
    sub.add_parser("context-grab")
    psg = sub.add_parser("screen-grab")
    psg.add_argument("--region", action="store_true")
    psg.add_argument("--copy", action="store_true")
    sub.add_parser("stats")
    sub.add_parser("salat")
    ppd = sub.add_parser("power-do")
    ppd.add_argument("action")
    ppd.add_argument("behavior", choices=["allow", "deny"])
    pcmd = sub.add_parser("cmd-do")
    pcmd.add_argument("prompt")
    pcmd.add_argument("behavior", choices=["allow", "deny"])
    pcln = sub.add_parser("clean-do")
    pcln.add_argument("behavior", choices=["allow", "deny"])
    ppt = sub.add_parser("pdf")
    ppt.add_argument("path")
    pts = sub.add_parser("tts-say")
    pts.add_argument("text", nargs="+")
    sub.add_parser("tts-stop")
    pcd = sub.add_parser("claude-decide")
    pcd.add_argument("id")
    pcd.add_argument("behavior", choices=["allow", "deny"])
    pcd.add_argument("--answer", default="")
    pcd.add_argument("--question", default="")
    pfa = sub.add_parser("focus-agent")
    pfa.add_argument("target")
    pas = sub.add_parser("agent-sessions")
    pas.add_argument("agent")
    prs = sub.add_parser("resume-session")
    prs.add_argument("agent")
    prs.add_argument("session_id")
    prs.add_argument("dir", nargs="?", default="")
    pnr = sub.add_parser("notif-reply")
    pnr.add_argument("id")
    pnr.add_argument("text")
    pnr.add_argument("--platform", default="")
    pnr.add_argument("--sender", default="")
    pnr.add_argument("--inline", action="store_true")
    ppst = sub.add_parser("paste")
    ppst.add_argument("text")
    ppst.add_argument("--enter", action="store_true")
    sub.add_parser("whatsapp-focus")
    sub.add_parser("wa-bridge-status")
    sub.add_parser("wa-bridge-start")
    sub.add_parser("tg-bridge-status")
    sub.add_parser("tg-bridge-start")
    sub.add_parser("tg-bridge-logout")
    ptgl = sub.add_parser("tg-bridge-login")
    ptgl.add_argument("api_id")
    ptgl.add_argument("api_hash")
    ptgl.add_argument("phone")
    ptgq = sub.add_parser("tg-bridge-qr")
    ptgq.add_argument("api_id", nargs="?", default="")
    ptgq.add_argument("api_hash", nargs="?", default="")
    ptgv = sub.add_parser("tg-bridge-verify")
    ptgv.add_argument("code", nargs="?", default="")
    ptgv.add_argument("--password", default="")
    psch = sub.add_parser("social-chats")
    psch.add_argument("platform")
    psms = sub.add_parser("social-messages")
    psms.add_argument("platform")
    psms.add_argument("chat_id")
    pssd = sub.add_parser("social-send")
    pssd.add_argument("platform")
    pssd.add_argument("chat_id")
    pssd.add_argument("text")
    psrn = sub.add_parser("social-rename")
    psrn.add_argument("platform")
    psrn.add_argument("chat_id")
    psrn.add_argument("name")
    pssm = sub.add_parser("social-send-media")
    pssm.add_argument("platform")
    pssm.add_argument("chat_id")
    pssm.add_argument("file_path")
    pssm.add_argument("--kind", default="image")
    sub.add_parser("gmail-status")
    sub.add_parser("gmail-poll")
    pgml = sub.add_parser("gmail-login")
    pgml.add_argument("email")
    pgml.add_argument("password")
    pgmsw = sub.add_parser("gmail-switch")
    pgmsw.add_argument("email")
    pgmrm = sub.add_parser("gmail-remove")
    pgmrm.add_argument("email")
    pgmr = sub.add_parser("gmail-reply")
    pgmr.add_argument("to_addr")
    pgmr.add_argument("subject")
    pgmr.add_argument("body")
    sub.add_parser("prefs-get")
    pps = sub.add_parser("prefs-set")
    pps.add_argument("payload")
    sub.add_parser("agenda-list")
    paga = sub.add_parser("agenda-add")
    paga.add_argument("date")
    paga.add_argument("text")
    pagd = sub.add_parser("agenda-del")
    pagd.add_argument("event_id")

    # Phase 1-5 Management, Intelligence & Diagnostic CLI subcommands
    pev = sub.add_parser("events")
    pev.add_argument("--limit", type=int, default=20)
    pev.add_argument("--filter", default="")
    paud = sub.add_parser("audit")
    paud.add_argument("--limit", type=int, default=20)
    pund = sub.add_parser("undo")
    pund.add_argument("--id", default="")
    sub.add_parser("tasks")
    ptc = sub.add_parser("task-cancel")
    ptc.add_argument("target", nargs="?", default="all")
    sub.add_parser("ipc-health")
    pipc = sub.add_parser("ipc-call")
    pipc.add_argument("target")
    pipc.add_argument("method")
    pipc.add_argument("args", nargs="*")
    sub.add_parser("plugins")
    pskt = sub.add_parser("skill-toggle")
    pskt.add_argument("name")
    pskt.add_argument("state", choices=["on", "off"])
    sub.add_parser("sessions-list")
    psld = sub.add_parser("sessions-load")
    psld.add_argument("session_key")
    psb = sub.add_parser("sandbox")
    psb.add_argument("--net", action="store_true")
    psb.add_argument("command", nargs="+")
    pms = sub.add_parser("memory-search")
    pms.add_argument("query", nargs="+")
    pme = sub.add_parser("memory-export")
    pme.add_argument("--out", default="")
    sub.add_parser("router-stats")
    pcp = sub.add_parser("context-privacy")
    pcp.add_argument("mode", nargs="?", default="status", choices=["status", "on", "off", "clip-on", "clip-off", "ocr-on", "ocr-off"])

    ppr = sub.add_parser("project")
    ppr.add_argument("name", nargs="?", default="")
    sub.add_parser("center")
    ptl = sub.add_parser("timeline")
    ptl.add_argument("query", nargs="*")
    sub.add_parser("persona")

    # v4 Feature CLI subcommands (Quick Settings, Notifications, Smart Shelf Pins/Actions, BG Queue, AT-SPI)
    sub.add_parser("quick-settings")
    pqset = sub.add_parser("quick-set")
    pqset.add_argument("key")
    pqset.add_argument("value")

    pnl = sub.add_parser("notif-list")
    pnl.add_argument("--limit", type=int, default=25)
    sub.add_parser("social-pin-status")
    psps = sub.add_parser("social-pin-set")
    psps.add_argument("pin")
    pspv = sub.add_parser("social-pin-verify")
    pspv.add_argument("pin")
    prpn = sub.add_parser("remote-perm-notify")
    prpn.add_argument("payload")
    pch = sub.add_parser("chime")
    pch.add_argument("kind", nargs="?", default="complete")
    pnlog = sub.add_parser("notif-log")
    pnlog.add_argument("title")
    pnlog.add_argument("--body", default="")
    pnlog.add_argument("--kind", default="info")
    pnlog.add_argument("--platform", default="Jimmy")
    pnlog.add_argument("--icon", default="notifications")
    pnlog.add_argument("--accent", default="#bd95ff")
    pnlog.add_argument("--notif-id", default="")
    pnlog.add_argument("--sender", default="")
    pnlog.add_argument("--inline", action="store_true")
    sub.add_parser("notif-read")
    sub.add_parser("notif-clear")
    pnd = sub.add_parser("notif-del")
    pnd.add_argument("id", type=int)

    sub.add_parser("pins-list")
    ppa = sub.add_parser("pins-add")
    ppa.add_argument("--label", default="")
    ppa.add_argument("text", nargs="+")
    sub.add_parser("pins-paste")
    ppr_rm = sub.add_parser("pins-remove")
    ppr_rm.add_argument("id")
    ppr_cp = sub.add_parser("pins-copy")
    ppr_cp.add_argument("id")
    pfa2 = sub.add_parser("file-action")
    pfa2.add_argument("action", choices=["ocr", "compress"])
    pfa2.add_argument("path")

    sub.add_parser("test")

    args = p.parse_args()
    dispatch = {
        "lyrics": cmd_lyrics,
        "art-color": cmd_art_color,
        "media-art": cmd_media_art,
        "shelf-list": cmd_shelf_list,
        "shelf-add": cmd_shelf_add,
        "shelf-paste": cmd_shelf_paste,
        "shelf-remove": cmd_shelf_remove,
        "shelf-clear": cmd_shelf_clear,
        "shelf-capture": cmd_shelf_capture,
        "sys-hud": cmd_sys_hud,
        "cursor-watch": cmd_cursor_watch,
        "pins-list": cmd_pins_list,
        "pins-add": cmd_pins_add,
        "pins-paste": cmd_pins_paste,
        "pins-remove": cmd_pins_remove,
        "pins-copy": cmd_pins_copy,
        "file-action": cmd_file_action,
        "clip-list": cmd_clip_list,
        "clip-copy": cmd_clip_copy,
        "agents": cmd_agents,
        "spotify": cmd_spotify,
        "spotify-search": cmd_spotify_search,
        "ytmusic-search": cmd_ytmusic_search,
        "ytmusic-play": cmd_ytmusic_play,
        "voice-start": cmd_voice_start,
        "voice-stop": cmd_voice_stop,
        "voice-listen": cmd_voice_listen,
        "flow-toggle": cmd_flow_toggle,
        "context-grab": cmd_context_grab,
        "screen-grab": cmd_screen_grab,
        "power-do": cmd_power_do,
        "cmd-do": cmd_cmd_do,
        "clean-do": cmd_clean_do,
        "pdf": cmd_pdf,
        "tts-say": cmd_tts_say,
        "tts-stop": cmd_tts_stop,
        "claude-decide": cmd_claude_decide,
        "focus-agent": cmd_focus_agent,
        "agent-sessions": cmd_agent_sessions,
        "resume-session": cmd_resume_session,
        "notif-reply": cmd_notif_reply,
        "paste": cmd_paste,
        "whatsapp-focus": cmd_whatsapp_focus,
        "wa-bridge-status": lambda _a: sys.stdout.write(json.dumps(wa_bridge_status(), ensure_ascii=False) + "\n"),
        "wa-bridge-start": lambda _a: sys.stdout.write(json.dumps(wa_bridge_start(), ensure_ascii=False) + "\n"),
        "tg-bridge-status": lambda _a: sys.stdout.write(json.dumps(tg_bridge_status(), ensure_ascii=False) + "\n"),
        "tg-bridge-start": lambda _a: sys.stdout.write(json.dumps(tg_bridge_start(), ensure_ascii=False) + "\n"),
        "tg-bridge-logout": lambda _a: sys.stdout.write(json.dumps(tg_bridge_logout(), ensure_ascii=False) + "\n"),
        "tg-bridge-login": lambda a: sys.stdout.write(json.dumps(tg_bridge_login(a.api_id, a.api_hash, a.phone), ensure_ascii=False) + "\n"),
        "tg-bridge-qr": lambda a: sys.stdout.write(json.dumps(tg_bridge_qr(a.api_id, a.api_hash), ensure_ascii=False) + "\n"),
        "tg-bridge-verify": lambda a: sys.stdout.write(json.dumps(tg_bridge_verify(a.code, a.password), ensure_ascii=False) + "\n"),
        "social-chats": lambda a: sys.stdout.write(json.dumps(social_chats(a.platform), ensure_ascii=False) + "\n"),
        "social-messages": lambda a: sys.stdout.write(json.dumps(social_messages(a.platform, a.chat_id), ensure_ascii=False) + "\n"),
        "social-send": lambda a: sys.stdout.write(json.dumps(social_send(a.platform, a.chat_id, a.text), ensure_ascii=False) + "\n"),
        "social-rename": lambda a: sys.stdout.write(json.dumps(social_rename(a.platform, a.chat_id, a.name), ensure_ascii=False) + "\n"),
        "social-send-media": lambda a: sys.stdout.write(json.dumps(social_send_media(a.platform, a.chat_id, a.file_path, a.kind), ensure_ascii=False) + "\n"),
        "gmail-status": lambda _a: sys.stdout.write(json.dumps(gmail_status(), ensure_ascii=False) + "\n"),
        "gmail-poll": lambda _a: sys.stdout.write(json.dumps(gmail_poll_new(), ensure_ascii=False) + "\n"),
        "gmail-login": lambda a: sys.stdout.write(json.dumps(gmail_login(a.email, a.password), ensure_ascii=False) + "\n"),
        "gmail-switch": lambda a: sys.stdout.write(json.dumps(gmail_switch(a.email), ensure_ascii=False) + "\n"),
        "gmail-remove": lambda a: sys.stdout.write(json.dumps(gmail_remove(a.email), ensure_ascii=False) + "\n"),
        "gmail-reply": lambda a: sys.stdout.write(json.dumps(gmail_reply(a.to_addr, a.subject, a.body), ensure_ascii=False) + "\n"),
        "remote-perm-notify": lambda a: sys.stdout.write(json.dumps(remote_perm_notify(a.payload), ensure_ascii=False) + "\n"),
        "chime": lambda a: cmd_chime(a.kind),
        "prefs-get": cmd_prefs_get,
        "prefs-set": cmd_prefs_set,
        "agenda-list": lambda _a: sys.stdout.write(json.dumps(agenda_list(), ensure_ascii=False) + "\n"),
        "agenda-add": lambda a: sys.stdout.write(json.dumps(agenda_add(a.date, a.text), ensure_ascii=False) + "\n"),
        "agenda-del": lambda a: sys.stdout.write(json.dumps(agenda_del(a.event_id), ensure_ascii=False) + "\n"),
    }

    try:
        if args.cmd == "ask":
            rid = init_request_context(args.req_id, timeout_sec=args.timeout)
            register_task(rid, "ask", " ".join(args.prompt))
            try:
                cmd_ask(args)
            finally:
                cancel_watchdog()
                unregister_task(rid)
        elif args.cmd in dispatch:
            dispatch[args.cmd](args)
        elif args.cmd == "stats":
            log_event("stats", "cli", level="Safe")
            sys.stdout.write(stats_text() + "\n")
        elif args.cmd == "salat":
            sys.stdout.write(salat_text() + "\n")
        elif args.cmd == "events":
            sys.stdout.write(json.dumps(query_events(args.limit, args.filter), ensure_ascii=False, indent=2) + "\n")
        elif args.cmd == "audit":
            sys.stdout.write(json.dumps(query_audit(args.limit), ensure_ascii=False, indent=2) + "\n")
        elif args.cmd == "undo":
            sys.stdout.write(json.dumps(undo_last_operation(args.id), ensure_ascii=False, indent=2) + "\n")
        elif args.cmd == "tasks":
            sys.stdout.write(json.dumps(list_running_tasks(), ensure_ascii=False, indent=2) + "\n")
        elif args.cmd == "task-cancel":
            sys.stdout.write(json.dumps(cancel_task(args.target), ensure_ascii=False, indent=2) + "\n")
        elif args.cmd == "ipc-health":
            ready = is_quickshell_ready("jimmy")
            reconn = ensure_quickshell_connected("jimmy") if not ready else True
            sys.stdout.write(json.dumps({"ready": ready, "connected": reconn}) + "\n")
        elif args.cmd == "ipc-call":
            res = call_quickshell_ipc(args.target, args.method, *args.args)
            sys.stdout.write(json.dumps(res, ensure_ascii=False) + "\n")
        elif args.cmd == "plugins":
            sys.stdout.write(json.dumps(list_plugins(), ensure_ascii=False, indent=2) + "\n")
        elif args.cmd == "skill-toggle":
            res = set_skill_enabled(args.name, args.state == "on")
            sys.stdout.write(json.dumps(res, ensure_ascii=False) + "\n")
        elif args.cmd == "sessions-list":
            sys.stdout.write(json.dumps(list_conversation_sessions(limit=20), ensure_ascii=False) + "\n")
        elif args.cmd == "sessions-load":
            sys.stdout.write(json.dumps(get_recent_conversation(args.session_key, limit=30), ensure_ascii=False) + "\n")
        elif args.cmd == "sandbox":
            res = run_sandboxed(" ".join(args.command), allow_net=args.net)
            sys.stdout.write(json.dumps(res, ensure_ascii=False, indent=2) + "\n")
        elif args.cmd == "memory-search":
            sys.stdout.write(search_memories(" ".join(args.query)) + "\n")
        elif args.cmd == "memory-export":
            sys.stdout.write(json.dumps(export_memories(args.out), ensure_ascii=False, indent=2) + "\n")
        elif args.cmd == "router-stats":
            sys.stdout.write(json.dumps(get_router_metrics_summary(), ensure_ascii=False, indent=2) + "\n")
        elif args.cmd == "context-privacy":
            m = args.mode
            if m != "status":
                patch = {
                    "on": {"enabled": True},
                    "off": {"enabled": False},
                    "clip-on": {"share_clipboard": True, "share_selection": True},
                    "clip-off": {"share_clipboard": False, "share_selection": False},
                    "ocr-on": {"share_ocr": True},
                    "ocr-off": {"share_ocr": False},
                }[m]
                update_privacy_config(patch)
            sys.stdout.write(json.dumps(get_privacy_config(), ensure_ascii=False, indent=2) + "\n")
        elif args.cmd == "project":
            sys.stdout.write(json.dumps(inspect_project(args.name), ensure_ascii=False, indent=2) + "\n")
        elif args.cmd == "center":
            sys.stdout.write(json.dumps(get_command_center_snapshot(), ensure_ascii=False, indent=2) + "\n")
        elif args.cmd == "timeline":
            sys.stdout.write(json.dumps(get_timeline(" ".join(args.query)), ensure_ascii=False, indent=2) + "\n")
        elif args.cmd == "persona":
            sys.stdout.write(json.dumps(get_personalization(), ensure_ascii=False, indent=2) + "\n")
        elif args.cmd == "quick-settings":
            sys.stdout.write(json.dumps(get_quick_settings_state(), ensure_ascii=False) + "\n")
        elif args.cmd == "quick-set":
            sys.stdout.write(json.dumps(apply_quick_setting(args.key, args.value), ensure_ascii=False) + "\n")
        elif args.cmd == "notif-list":
            sys.stdout.write(json.dumps(list_notifications(limit=args.limit), ensure_ascii=False) + "\n")
        elif args.cmd == "social-pin-status":
            sys.stdout.write(json.dumps(social_pin_status(), ensure_ascii=False) + "\n")
        elif args.cmd == "social-pin-set":
            sys.stdout.write(json.dumps(social_pin_set(args.pin), ensure_ascii=False) + "\n")
        elif args.cmd == "social-pin-verify":
            sys.stdout.write(json.dumps(social_pin_verify(args.pin), ensure_ascii=False) + "\n")
        elif args.cmd == "notif-log":
            res = log_notification(
                args.title, body=args.body, kind=args.kind, platform=args.platform,
                icon=args.icon, accent=args.accent, notif_id=args.notif_id,
                sender=args.sender, has_inline_reply=bool(args.inline),
            )
            sys.stdout.write(json.dumps(res, ensure_ascii=False) + "\n")
        elif args.cmd == "notif-read":
            sys.stdout.write(json.dumps(mark_all_notifications_read(), ensure_ascii=False) + "\n")
        elif args.cmd == "notif-clear":
            sys.stdout.write(json.dumps(clear_notifications(), ensure_ascii=False) + "\n")
        elif args.cmd == "notif-del":
            sys.stdout.write(json.dumps(delete_notification(args.id), ensure_ascii=False) + "\n")
        elif args.cmd == "test":
            run_self_tests()
    except Exception as exc:
        err_msg = redact_secrets(str(exc))
        log_event(args.cmd, f"unhandled: {err_msg}", engine="core", level="Normal", status="err")
        emit({"error": err_msg, "done": True})


if __name__ == "__main__":
    main()
