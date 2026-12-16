"""Jimmy Notch for Windows 11 — PySide6 (Qt6 QML) entry point with full Linux parity.

Features:
- Exact Linux Floating Dynamic Island QML shell, shaders, mascot eyes & all 14 pages
- Top-center DPI-aware frameless transparent window with dynamic click-through mask
- System tray icon with quick-jump to all 14 pages + Peek previews + Quit
- Global Windows hotkey (Alt+Space) to toggle the notch from any app
- CLI IPC (`--ipc <cmd>`) matching Linux `qs ipc call notch ...`
"""
from __future__ import annotations

import ctypes
import os
import sys
from pathlib import Path


def _handle_inline_subcommand() -> None:
    """Support child Python invocations (`-c <code>` / `--term-pty`) even when frozen as JimmyNotch.exe."""
    if len(sys.argv) < 2:
        return
    args = list(sys.argv[1:])
    while args and args[0] == "-u":
        args.pop(0)
    if not args:
        return
    if args[0] == "--term-pty":
        from backend.term_win import main as term_main

        sys.argv = ["term_win.py", *args[1:]]
        term_main()
        raise SystemExit(0)
    if args[0] == "-c" and len(args) >= 2:
        code = args[1]
        sys.argv = ["-c", *args[2:]]
        exec(compile(code, "<inline>", "exec"), {"__name__": "__main__"})
        raise SystemExit(0)
    if args[0] == "--ipc" and len(args) >= 2:
        from backend.ai import get_data_dir

        ipc_file = get_data_dir() / "runtime" / "jimmy" / "ipc_cmd.txt"
        ipc_file.parent.mkdir(parents=True, exist_ok=True)
        ipc_file.write_text(" ".join(args[1:]), encoding="utf-8")
        raise SystemExit(0)


def _ensure_ssl_cert_file() -> None:
    """Populate SSL_CERT_FILE from certifi so fresh Windows 11 installs have all Root CAs (e.g. ISRG Root X1)."""
    if os.environ.get("SSL_CERT_FILE"):
        return
    for mod_name in ("certifi", "pip._vendor.certifi"):
        try:
            mod = __import__(mod_name, fromlist=["where"])
            pem = mod.where()
            if pem and os.path.isfile(pem):
                os.environ["SSL_CERT_FILE"] = pem
                return
        except Exception:
            continue


_ensure_ssl_cert_file()
_handle_inline_subcommand()

# Match Linux shell.qml pragmas for crisp glyph rasterization & Direct3D11 GPU shaders
os.environ.setdefault("QML_DISABLE_DISTANCEFIELD", "1")
if sys.platform == "win32":
    os.environ.setdefault("QSG_RHI_BACKEND", "d3d11")

import PySide6.QtMultimedia  # noqa: F401
import PySide6.QtSvg  # noqa: F401
from PySide6.QtCore import QAbstractNativeEventFilter, QMetaObject, QTimer, Qt, QUrl, Q_ARG
from PySide6.QtGui import QAction, QColor, QFont, QFontDatabase, QIcon, QPainter, QPixmap
from PySide6.QtQml import QQmlApplicationEngine
from PySide6.QtQuick import QQuickWindow
from PySide6.QtQuickControls2 import QQuickStyle
from PySide6.QtWidgets import (
    QApplication,
    QDialog,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QMenu,
    QPushButton,
    QSystemTrayIcon,
    QVBoxLayout,
)

from backend.ai import add_ai_account, get_data_dir, list_ai_accounts_public
from backend.bridge import NotchBackend

IS_WINDOWS = sys.platform == "win32"
WM_HOTKEY = 0x0312
MOD_ALT = 0x0001
MOD_NOREPEAT = 0x4000
VK_SPACE = 0x20
HOTKEY_ID = 0x4A4E  # "JN"

PAGES_MENU = [
    ("Control Hub", "hub"),
    ("Music", "music"),
    ("Ask AI", "ask"),
    ("Coding Agents", "agents"),
    ("Calendar", "calendar"),
    ("Weather", "weather"),
    ("System", "system"),
    ("Mirror", "mirror"),
    ("Prayer Times", "prayer"),
    ("Social", "social"),
    ("Monitor & RAM", "monitor"),
    ("Stocks", "stocks"),
    ("Termi-Notch", "terminal"),
    ("AlienFX", "alienfx"),
]


def resource_path(rel: str) -> Path:
    base = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parent))
    return base / rel


def _make_tray_icon() -> QIcon:
    pm = QPixmap(64, 64)
    pm.fill(Qt.GlobalColor.transparent)
    p = QPainter(pm)
    p.setRenderHint(QPainter.RenderHint.Antialiasing)
    p.setBrush(QColor("#050507"))
    p.setPen(QColor("#27272A"))
    p.drawRoundedRect(6, 18, 52, 28, 14, 14)
    p.setBrush(QColor("#FFFFFF"))
    p.setPen(Qt.PenStyle.NoPen)
    p.drawRoundedRect(22, 26, 7, 12, 3.5, 3.5)
    p.drawRoundedRect(35, 26, 7, 12, 3.5, 3.5)
    p.end()
    return QIcon(pm)


class _WinHotkeyFilter(QAbstractNativeEventFilter):
    """Listen for global Alt+Space hotkey on Windows."""

    def __init__(self, on_trigger):
        super().__init__()
        self._on_trigger = on_trigger

    def nativeEventFilter(self, event_type, message):
        if event_type == b"windows_generic_MSG" and message is not None:
            try:
                from ctypes import wintypes

                msg = wintypes.MSG.from_address(int(message))
                if msg.message == WM_HOTKEY and msg.wParam == HOTKEY_ID:
                    self._on_trigger()
                    return True, 0
            except Exception:
                pass
        return False, 0


def _open_ai_account_dialog(backend: NotchBackend) -> None:
    dlg = QDialog()
    dlg.setWindowTitle("Jimmy Notch — Connect AI Account")
    dlg.setFixedWidth(420)
    dlg.setStyleSheet(
        "QDialog{background:#0D0E12;color:#F4F4F6;}"
        "QLabel{color:#E4E4E7;font-size:12px;}"
        "QLineEdit{background:#18181D;color:#FFFFFF;border:1px solid #2E2E36;border-radius:8px;padding:7px 10px;font-size:12px;}"
        "QPushButton{background:#27272F;color:#FFFFFF;border:none;border-radius:8px;padding:7px 14px;font-weight:600;}"
        "QPushButton#primary{background:#0A84FF;color:#FFFFFF;}"
    )
    lay = QVBoxLayout(dlg)
    lay.setSpacing(10)
    cur = list_ai_accounts_public()
    active_lbl = cur.get("active_email") or "None configured yet"
    info = QLabel(
        f"<b>Active AI Account:</b> {active_lbl}<br><br>"
        "Paste an API key below (auto-detected):<br>"
        "• <b>Google Gemini:</b> <code>AIza...</code> (free at aistudio.google.com)<br>"
        "• <b>OpenAI:</b> <code>sk-...</code> &nbsp; • <b>Groq:</b> <code>gsk_...</code><br>"
        "• <b>OpenRouter:</b> <code>sk-or-...</code> &nbsp; • <b>Local Ollama:</b> type <code>ollama</code>"
    )
    info.setWordWrap(True)
    lay.addWidget(info)

    name_in = QLineEdit()
    name_in.setPlaceholderText("Account label (optional, e.g. My Gemini / Work OpenAI)")
    lay.addWidget(name_in)

    key_in = QLineEdit()
    key_in.setEchoMode(QLineEdit.EchoMode.Password)
    key_in.setPlaceholderText("API Key (AIza..., sk-..., gsk_..., sk-or-..., or ollama)")
    lay.addWidget(key_in)

    model_in = QLineEdit()
    model_in.setPlaceholderText("Custom model (optional, e.g. gemini-2.5-flash / gpt-4o-mini)")
    lay.addWidget(model_in)

    status_lbl = QLabel("")
    status_lbl.setStyleSheet("color:#FF453A;font-size:11px;")
    lay.addWidget(status_lbl)

    btns = QHBoxLayout()
    btns.addStretch(1)
    cancel_btn = QPushButton("Cancel")
    save_btn = QPushButton("Save & Activate")
    save_btn.setObjectName("primary")
    btns.addWidget(cancel_btn)
    btns.addWidget(save_btn)
    lay.addLayout(btns)

    def on_save():
        res = add_ai_account(name_in.text().strip(), key_in.text().strip(), model=model_in.text().strip())
        if not res.get("ok"):
            status_lbl.setText(str(res.get("error") or "Please enter an API key"))
            return
        backend.peekRequested.emit("AI Account Ready", str(res.get("active_email") or "Connected"), "#30D158")
        dlg.accept()

    cancel_btn.clicked.connect(dlg.reject)
    save_btn.clicked.connect(on_save)
    dlg.exec()


def _position_top_center(window, app: QApplication) -> None:
    screen = app.primaryScreen()
    if screen is None:
        return
    geo = screen.geometry()
    x = geo.x() + (geo.width() - window.width()) // 2
    y = geo.y()
    window.setPosition(x, y)


def main() -> int:
    QQuickWindow.setDefaultAlphaBuffer(True)

    app = QApplication(sys.argv)
    app.setApplicationName("Jimmy Notch")
    app.setQuitOnLastWindowClosed(False)
    QQuickStyle.setStyle("Basic")

    for font_file in sorted(resource_path("assets/fonts").glob("*")):
        if font_file.suffix.lower() in (".otf", ".ttf"):
            QFontDatabase.addApplicationFont(str(font_file))
    families = QFontDatabase.families()
    if "SF Pro Display" in families:
        app.setFont(QFont("SF Pro Display", 10))

    backend = NotchBackend()

    engine = QQmlApplicationEngine()
    engine.addImportPath(str(resource_path("qml/qscompat")))
    engine.rootContext().setContextProperty("backend", backend)

    qml_file = resource_path("qml/Main.qml")
    engine.load(QUrl.fromLocalFile(str(qml_file)))
    if not engine.rootObjects():
        return 1

    window = engine.rootObjects()[0]
    _position_top_center(window, app)
    backend.attach_window(window)

    screen = app.primaryScreen()
    if screen is not None:
        screen.geometryChanged.connect(lambda _g: _position_top_center(window, app))

    def toggle_notch():
        QMetaObject.invokeMethod(window, "toggleExpanded")

    def open_named(page_key: str):
        QMetaObject.invokeMethod(window, "openNamedPage", Q_ARG("QVariant", page_key))

    def test_peek(kind: str):
        QMetaObject.invokeMethod(window, "triggerTestPeek", Q_ARG("QVariant", kind))

    def open_ai_dialog():
        _open_ai_account_dialog(backend)

    backend.addAccountRequested.connect(lambda: QTimer.singleShot(0, open_ai_dialog))

    # Poll lightweight IPC command file (`JimmyNotch.exe --ipc openPage prayer`)
    ipc_file = get_data_dir() / "runtime" / "jimmy" / "ipc_cmd.txt"
    ipc_candidates: list[tuple[str, Path]] = [("local", ipc_file)]
    if IS_WINDOWS and os.environ.get("JIMMY_DEV_SMB") == "1":
        ipc_candidates.append(("smb", Path(r"\\host.lan\Data\ipc_cmd.txt")))
    last_seen: dict[str, str] = {}
    ipc_timer = QTimer(app)
    ipc_timer.setInterval(250)

    def _poll_ipc():
        for key, candidate in ipc_candidates:
            try:
                if not candidate.is_file():
                    continue
                raw = candidate.read_text(encoding="utf-8", errors="ignore").strip()
                if key == "local":
                    candidate.unlink(missing_ok=True)
                elif raw == last_seen.get(key):
                    continue
                last_seen[key] = raw
                if not raw:
                    continue
                parts = raw.split()
                if parts and parts[0].isdigit():
                    parts = parts[1:]
                if not parts:
                    continue
                cmd = parts[0].lower()
                arg = parts[1] if len(parts) > 1 else ""
                if cmd in ("toggle", "toggleisland"):
                    toggle_notch()
                elif cmd in ("close",):
                    QMetaObject.invokeMethod(window, "closeNotch")
                elif cmd in ("openpage", "page") and arg:
                    open_named(arg)
                elif cmd in ("peek", "testpeek"):
                    test_peek(arg or "charge")
            except Exception:
                pass

    ipc_timer.timeout.connect(_poll_ipc)
    ipc_timer.start()

    # System tray menu with all 14 pages & Peek previews
    tray = QSystemTrayIcon(_make_tray_icon(), app)
    tray.setToolTip("Jimmy Notch (Hover top pill or Alt+Space)")
    menu = QMenu()
    act_toggle = QAction("Toggle Notch (Alt+Space)", menu)
    act_toggle.triggered.connect(toggle_notch)
    menu.addAction(act_toggle)

    act_ai = QAction("AI Accounts / API Key...", menu)
    act_ai.triggered.connect(open_ai_dialog)
    menu.addAction(act_ai)

    pages_sub = menu.addMenu("Pages")
    for label, key in PAGES_MENU:
        act = QAction(label, pages_sub)
        act.triggered.connect(lambda _checked=False, k=key: open_named(k))
        pages_sub.addAction(act)

    peek_sub = menu.addMenu("Preview Peek")
    for label, kind in (("Charging", "charge"), ("Bluetooth", "bt"), ("Prayer Time", "prayer")):
        act = QAction(label, peek_sub)
        act.triggered.connect(lambda _checked=False, k=kind: test_peek(k))
        peek_sub.addAction(act)

    menu.addSeparator()
    act_quit = QAction("Quit Jimmy Notch", menu)
    act_quit.triggered.connect(app.quit)
    menu.addAction(act_quit)
    tray.setContextMenu(menu)
    tray.activated.connect(
        lambda reason: toggle_notch() if reason == QSystemTrayIcon.ActivationReason.Trigger else None
    )
    tray.show()

    hotkey_filter = None
    hotkey_registered = False
    if IS_WINDOWS:
        try:
            hotkey_filter = _WinHotkeyFilter(toggle_notch)
            app.installNativeEventFilter(hotkey_filter)
            hotkey_registered = bool(
                ctypes.windll.user32.RegisterHotKey(None, HOTKEY_ID, MOD_ALT | MOD_NOREPEAT, VK_SPACE)
            )
        except Exception:
            hotkey_registered = False

    try:
        return app.exec()
    finally:
        if IS_WINDOWS and hotkey_registered:
            try:
                ctypes.windll.user32.UnregisterHotKey(None, HOTKEY_ID)
            except Exception:
                pass


if __name__ == "__main__":
    raise SystemExit(main())
