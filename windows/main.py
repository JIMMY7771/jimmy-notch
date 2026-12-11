"""Jimmy Notch for Windows 11 — PySide6 (Qt6 QML) entry point.

Features:
- Top-center DPI-aware frameless transparent Dynamic Notch window
- System tray icon with Toggle / Quit actions
- Global Windows hotkey (Alt+Space) to toggle the notch from any app
- Automatic screen geometry repositioning on display/DPI changes
"""
from __future__ import annotations

import ctypes
import sys
from pathlib import Path

from PySide6.QtCore import QAbstractNativeEventFilter, QMetaObject, Qt, QUrl
from PySide6.QtGui import QAction, QColor, QIcon, QPainter, QPixmap
from PySide6.QtQml import QQmlApplicationEngine
from PySide6.QtQuick import QQuickWindow
from PySide6.QtWidgets import QApplication, QMenu, QSystemTrayIcon

from backend.bridge import NotchBackend

IS_WINDOWS = sys.platform == "win32"
WM_HOTKEY = 0x0312
MOD_ALT = 0x0001
MOD_NOREPEAT = 0x4000
VK_SPACE = 0x20
HOTKEY_ID = 0x4A4E  # "JN"


def resource_path(rel: str) -> Path:
    base = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parent))
    return base / rel


def _make_tray_icon() -> QIcon:
    pm = QPixmap(64, 64)
    pm.fill(Qt.GlobalColor.transparent)
    p = QPainter(pm)
    p.setRenderHint(QPainter.RenderHint.Antialiasing)
    p.setBrush(QColor("#08090D"))
    p.setPen(QColor("#38BDF8"))
    p.drawRoundedRect(6, 18, 52, 28, 14, 14)
    p.setBrush(QColor("#4ADE80"))
    p.setPen(Qt.PenStyle.NoPen)
    p.drawEllipse(16, 27, 10, 10)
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


def _position_top_center(window, app: QApplication) -> None:
    screen = app.primaryScreen()
    if screen is None:
        return
    geo = screen.geometry()
    x = geo.x() + (geo.width() - window.width()) // 2
    y = geo.y()
    window.setPosition(x, y)


def main() -> int:
    # Must run before the first window exists, otherwise the transparent
    # ApplicationWindow paints an opaque black box around the rounded notch.
    QQuickWindow.setDefaultAlphaBuffer(True)

    app = QApplication(sys.argv)
    app.setApplicationName("Jimmy Notch")
    app.setQuitOnLastWindowClosed(False)

    engine = QQmlApplicationEngine()
    backend = NotchBackend()
    engine.rootContext().setContextProperty("backend", backend)

    qml_file = resource_path("qml/Main.qml")
    engine.load(QUrl.fromLocalFile(str(qml_file)))
    if not engine.rootObjects():
        return 1

    window = engine.rootObjects()[0]
    _position_top_center(window, app)
    backend.attach_window(window)

    # Re-center automatically when monitor resolution or DPI changes
    screen = app.primaryScreen()
    if screen is not None:
        screen.geometryChanged.connect(lambda _g: _position_top_center(window, app))

    def toggle_notch():
        QMetaObject.invokeMethod(window, "toggleExpanded")

    # System tray menu
    tray = QSystemTrayIcon(_make_tray_icon(), app)
    tray.setToolTip("Jimmy Notch (Alt+Space to toggle)")
    menu = QMenu()
    act_toggle = QAction("Toggle Notch (Alt+Space)", menu)
    act_toggle.triggered.connect(toggle_notch)
    act_quit = QAction("Quit Jimmy Notch", menu)
    act_quit.triggered.connect(app.quit)
    menu.addAction(act_toggle)
    menu.addSeparator()
    menu.addAction(act_quit)
    tray.setContextMenu(menu)
    tray.activated.connect(
        lambda reason: toggle_notch() if reason == QSystemTrayIcon.ActivationReason.Trigger else None
    )
    tray.show()

    # Register global Alt+Space hotkey on Windows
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
