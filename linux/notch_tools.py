#!/usr/bin/env python3
"""Jimmy Notch Tools Backend: Screen OCR, Quick Translate, and iPhone Phone Drop."""
from __future__ import annotations

import argparse
import html
import http.server
import json
import os
import re
import socket
import socketserver
import subprocess
import time
import urllib.parse
from pathlib import Path

DROP_PORT = 8765
DROP_STATE_DIR = Path("/tmp/jimmy_phone_drop")
DROP_PID_FILE = DROP_STATE_DIR / "server.pid"
DROP_SHARE_FILE = DROP_STATE_DIR / "share.json"
DROP_MODE_FILE = DROP_STATE_DIR / "mode"
DROP_RECV_DIR = Path.home() / "Downloads" / "PhoneDrop"


def get_lan_ip() -> str:
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("1.1.1.1", 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return "127.0.0.1"


def get_tailscale_ip() -> str:
    try:
        r = subprocess.run(["tailscale", "ip", "-4"], capture_output=True, text=True, timeout=1.5)
        if r.returncode == 0 and r.stdout.strip():
            return r.stdout.strip().splitlines()[0].strip()
    except Exception:
        pass
    return ""


# ---------- PHONE DROP (iPhone <-> PC HTTP Drop + QR Code) ----------

def _drop_running() -> bool:
    if not DROP_PID_FILE.exists():
        return False
    try:
        pid = int(DROP_PID_FILE.read_text().strip())
        cmd = Path(f"/proc/{pid}/cmdline").read_bytes()
        return b"notch_tools.py" in cmd and b"drop-serve" in cmd
    except Exception:
        return False


def _read_share() -> list[str]:
    if not DROP_SHARE_FILE.exists():
        return []
    try:
        arr = json.loads(DROP_SHARE_FILE.read_text(encoding="utf-8"))
        return [p for p in arr if isinstance(p, str) and os.path.isfile(p)]
    except Exception:
        return []


def _write_share(files: list[str]) -> None:
    DROP_STATE_DIR.mkdir(parents=True, exist_ok=True)
    DROP_SHARE_FILE.write_text(json.dumps(files, ensure_ascii=False), encoding="utf-8")


def _read_mode(has_ts: bool) -> str:
    if DROP_MODE_FILE.exists():
        m = DROP_MODE_FILE.read_text(encoding="utf-8").strip()
        if m == "lan":
            return "lan"
        if m == "tailscale" and has_ts:
            return "tailscale"
    return "tailscale" if has_ts else "lan"


def _drop_status_dict() -> dict:
    lan = get_lan_ip()
    ts = get_tailscale_ip()
    lan_url = f"http://{lan}:{DROP_PORT}"
    ts_url = f"http://{ts}:{DROP_PORT}" if ts else ""
    mode = _read_mode(bool(ts_url))
    url = ts_url if (mode == "tailscale" and ts_url) else lan_url
    running = _drop_running()
    files = _read_share()
    qr_path = ""
    if running:
        DROP_STATE_DIR.mkdir(parents=True, exist_ok=True)
        qr_file = DROP_STATE_DIR / f"qr_{mode}.png"
        try:
            subprocess.run(
                ["qrencode", "-s", "6", "-m", "2", "-o", str(qr_file), url],
                capture_output=True,
                timeout=3,
            )
            if qr_file.exists():
                qr_path = "file://" + str(qr_file)
        except Exception:
            pass
    return {
        "ok": True,
        "running": running,
        "mode": mode,
        "url": url,
        "lanUrl": lan_url,
        "tsUrl": ts_url,
        "qr": qr_path,
        "files": [{"path": p, "name": os.path.basename(p), "size": os.path.getsize(p)} for p in files],
        "recvDir": str(DROP_RECV_DIR),
    }


def _fmt_bytes(n: float) -> str:
    if n >= 1073741824:
        return f"{n / 1073741824:.2f} GB"
    if n >= 1048576:
        return f"{n / 1048576:.1f} MB"
    if n >= 1024:
        return f"{max(1, int(n // 1024))} KB"
    return f"{max(0, int(n))} B"


def _fmt_eta(sec: float) -> str:
    s = max(0, int(round(sec)))
    if s < 60:
        return f"~{max(1, s)}s"
    m, rem = divmod(s, 60)
    if m < 60:
        return f"~{m}m {rem:02d}s"
    h, m = divmod(m, 60)
    return f"~{h}h {m:02d}m"


def _emit_transfer(
    tid: str,
    seq: int,
    direction: str,
    name: str,
    done: int,
    total: int,
    speed_bps: float,
    status: str,
) -> None:
    pct = 100 if status == "done" else (int(min(99, max(0, round((done * 100.0) / total)))) if total > 0 else 0)
    speed_s = f"{_fmt_bytes(speed_bps)}/s" if speed_bps > 0 else ""
    eta_s = _fmt_eta((total - done) / speed_bps) if (status == "transferring" and speed_bps > 100 and total > done) else ""
    if status == "done":
        sub = f"{_fmt_bytes(total)} · {'Saved' if direction == 'up' else 'Sent'}"
    elif status == "error":
        sub = "Interrupted"
    else:
        parts = [f"{_fmt_bytes(done)} / {_fmt_bytes(total)}"]
        if speed_s:
            parts.append(speed_s)
        sub = " · ".join(parts)
    payload = json.dumps(
        {
            "id": tid,
            "seq": seq,
            "dir": direction,
            "name": name,
            "done": done,
            "total": total,
            "pct": pct,
            "speed": speed_s,
            "eta": eta_s,
            "sub": sub,
            "status": status,
        },
        ensure_ascii=False,
    )
    try:
        subprocess.Popen(
            ["qs", "-c", "jimmy", "ipc", "call", "notch", "showTransfer", payload],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    except Exception:
        pass


MOBILE_HTML = """<!doctype html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Drop</title>
<style>
body{margin:0;font-family:-apple-system,system-ui,sans-serif;background:#000;color:#f5f5f7;padding:24px 18px}
.card{background:#121214;border:1px solid #222226;border-radius:20px;padding:18px;margin-bottom:14px}
h1{font-size:17px;font-weight:600;margin:0 0 14px;letter-spacing:-.2px}
.btn{display:block;width:100%;box-sizing:border-box;text-align:center;background:#0a84ff;color:#fff;border:0;border-radius:14px;padding:14px;font-size:15px;font-weight:600;cursor:pointer}
.btn:disabled{opacity:.45}
.item{display:flex;justify-content:space-between;align-items:center;padding:11px 0;border-top:1px solid #222226;gap:10px}
.item:first-of-type{border-top:0;padding-top:0}
.item a{color:#0a84ff;text-decoration:none;font-weight:600;font-size:14px;white-space:nowrap}
.nm{font-size:14px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.empty{color:#71717a;font-size:13px;margin:0}
#pw{display:none;margin-top:14px}
.prow{display:flex;justify-content:space-between;font-size:13px;font-weight:600;margin-bottom:7px;gap:8px;font-variant-numeric:tabular-nums}
.prow span:first-child{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.track{height:4px;background:#27272a;border-radius:999px;overflow:hidden}
#bar{height:100%;width:0%;background:#0a84ff;border-radius:999px;transition:width .18s ease}
#meta{margin-top:7px;font-size:12px;color:#8e8e93;font-variant-numeric:tabular-nums}
</style></head><body>
<div class="card">
<h1>Send to PC</h1>
<input id="f" type="file" multiple style="display:none">
<button id="b" class="btn" onclick="document.getElementById('f').click()">Choose Files</button>
<div id="pw">
  <div class="prow"><span id="pn"></span><span id="pp">0%</span></div>
  <div class="track"><div id="bar"></div></div>
  <div id="meta"></div>
</div>
</div>
<div class="card">
<h1>From PC</h1>
__FILES__
</div>
<script>
const inp=document.getElementById('f'), btn=document.getElementById('b');
const pw=document.getElementById('pw'), pn=document.getElementById('pn'), pp=document.getElementById('pp'), bar=document.getElementById('bar'), meta=document.getElementById('meta');
const fmtB=n=>n>=1073741824?(n/1073741824).toFixed(2)+' GB':n>=1048576?(n/1048576).toFixed(1)+' MB':Math.max(1,Math.round(n/1024))+' KB';
const fmtEta=s=>{s=Math.max(1,Math.round(s));return s<60?'~'+s+'s':'~'+Math.floor(s/60)+'m '+String(s%60).padStart(2,'0')+'s';};
function sendOne(file, idx, count){
  return new Promise((res, rej)=>{
    const xhr=new XMLHttpRequest();
    const t0=Date.now();
    pw.style.display='block'; pn.textContent=(count>1?'('+idx+'/'+count+') ':'')+file.name;
    pp.style.color='#0a84ff'; pp.textContent='0%'; bar.style.width='0%'; bar.style.background='#0a84ff'; meta.textContent='';
    xhr.upload.onprogress=e=>{
      if(!e.lengthComputable) return;
      const pct=Math.min(99, Math.round(e.loaded*100/e.total));
      const spd=e.loaded/Math.max(0.15, (Date.now()-t0)/1000);
      const eta=spd>100?fmtEta((e.total-e.loaded)/spd):'';
      pp.textContent=eta?pct+'% · '+eta:pct+'%'; bar.style.width=pct+'%';
      meta.textContent=fmtB(e.loaded)+' / '+fmtB(e.total)+' · '+fmtB(spd)+'/s';
    };
    xhr.onload=()=>{
      if(xhr.status>=200&&xhr.status<300){pp.style.color='#30d158';pp.textContent='Done';bar.style.width='100%';bar.style.background='#30d158';res();}
      else rej(new Error('HTTP '+xhr.status));
    };
    xhr.onerror=()=>rej(new Error('Network error'));
    xhr.open('POST','/upload?name='+encodeURIComponent(file.name)+'&idx='+idx+'&count='+count);
    xhr.send(file);
  });
}
inp.onchange=async()=>{
  if(!inp.files.length) return;
  btn.disabled=true;
  const list=[...inp.files];
  try{
    for(let i=0;i<list.length;i++) await sendOne(list[i], i+1, list.length);
    meta.textContent=list.length>1?list.length+' files saved':'Saved';
  }catch(e){
    pp.style.color='#ff453a'; pp.textContent='Failed'; bar.style.background='#ff453a';
    meta.textContent=e.message||'Error';
  }
  btn.disabled=false; inp.value='';
};
</script></body></html>"""


class _DropHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass

    def do_HEAD(self):
        self._serve_get(head_only=True)

    def do_GET(self):
        self._serve_get(head_only=False)

    def _serve_get(self, head_only: bool = False):
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path == "/":
            files = _read_share()
            if files:
                rows = []
                for idx, fp in enumerate(files):
                    bn = html.escape(os.path.basename(fp))
                    sz = os.path.getsize(fp)
                    sz_s = f"{sz/1048576:.1f} MB" if sz >= 1048576 else f"{max(1, sz//1024)} KB"
                    rows.append(f'<div class="item"><span class="nm">{bn} ({sz_s})</span><a href="/dl/{idx}">Download</a></div>')
                block = "".join(rows)
            else:
                block = '<p class="empty">No files</p>'
            page = MOBILE_HTML.replace("__FILES__", block).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(page)))
            self.end_headers()
            if not head_only:
                self.wfile.write(page)
            return

        if parsed.path.startswith("/dl/"):
            try:
                idx = int(parsed.path.split("/dl/", 1)[1])
                files = _read_share()
                fp = Path(files[idx])
                sz = fp.stat().st_size
                ascii_name = re.sub(r'[^A-Za-z0-9._ -]', '_', fp.name) or "file"
                utf8_name = urllib.parse.quote(fp.name)
                self.send_response(200)
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Content-Disposition", f'attachment; filename="{ascii_name}"; filename*=UTF-8\'\'{utf8_name}')
                self.send_header("Content-Length", str(sz))
                self.end_headers()
                if not head_only:
                    tid = f"dn-{int(time.time() * 1000)}"
                    seq = 0
                    sent = 0
                    t0 = time.monotonic()
                    last_t = t0
                    last_b = 0
                    ema_spd = 0.0
                    _emit_transfer(tid, seq, "down", fp.name, 0, sz, 0.0, "transferring")
                    try:
                        with open(fp, "rb") as f:
                            while True:
                                chunk = f.read(65536)
                                if not chunk:
                                    break
                                self.wfile.write(chunk)
                                sent += len(chunk)
                                now = time.monotonic()
                                if now - last_t >= 0.25 and sent < sz:
                                    inst = (sent - last_b) / max(0.05, now - last_t)
                                    ema_spd = inst if ema_spd <= 0 else (0.4 * inst + 0.6 * ema_spd)
                                    seq += 1
                                    _emit_transfer(tid, seq, "down", fp.name, sent, sz, ema_spd, "transferring")
                                    last_t, last_b = now, sent
                        seq += 1
                        _emit_transfer(tid, seq, "down", fp.name, sz, sz, sz / max(0.05, time.monotonic() - t0), "done")
                    except Exception:
                        seq += 1
                        _emit_transfer(tid, seq, "down", fp.name, sent, sz, ema_spd, "error")
                return
            except Exception:
                self.send_error(404)
                return

        self.send_error(404)

    def do_POST(self):
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path != "/upload":
            self.send_error(404)
            return
        qs = urllib.parse.parse_qs(parsed.query)
        raw_name = (qs.get("name") or ["upload.bin"])[0]
        idx_s = (qs.get("idx") or [""])[0]
        cnt_s = (qs.get("count") or [""])[0]
        safe_name = re.sub(r"[^A-Za-z0-9._ -]", "_", os.path.basename(raw_name)).strip() or "upload.bin"
        length = int(self.headers.get("Content-Length") or 0)
        if length <= 0 or length > 500 * 1024 * 1024:
            self.send_error(400)
            return
        DROP_RECV_DIR.mkdir(parents=True, exist_ok=True)
        dest = DROP_RECV_DIR / safe_name
        if dest.exists():
            stem, suf = dest.stem, dest.suffix
            n = 1
            while (DROP_RECV_DIR / f"{stem}_{n}{suf}").exists():
                n += 1
            dest = DROP_RECV_DIR / f"{stem}_{n}{suf}"
        label = f"({idx_s}/{cnt_s}) {dest.name}" if (idx_s and cnt_s and cnt_s != "1") else dest.name
        tid = f"up-{int(time.time() * 1000)}"
        seq = 0
        done = 0
        t0 = time.monotonic()
        last_t = t0
        last_b = 0
        ema_spd = 0.0
        _emit_transfer(tid, seq, "up", label, 0, length, 0.0, "transferring")
        remaining = length
        try:
            with open(dest, "wb") as f:
                while remaining > 0:
                    chunk = self.rfile.read(min(65536, remaining))
                    if not chunk:
                        break
                    f.write(chunk)
                    done += len(chunk)
                    remaining -= len(chunk)
                    now = time.monotonic()
                    if now - last_t >= 0.25 and remaining > 0:
                        inst = (done - last_b) / max(0.05, now - last_t)
                        ema_spd = inst if ema_spd <= 0 else (0.4 * inst + 0.6 * ema_spd)
                        seq += 1
                        _emit_transfer(tid, seq, "up", label, done, length, ema_spd, "transferring")
                        last_t, last_b = now, done
        except Exception:
            dest.unlink(missing_ok=True)
            seq += 1
            _emit_transfer(tid, seq, "up", label, done, length, ema_spd, "error")
            return
        if remaining > 0:
            dest.unlink(missing_ok=True)
            seq += 1
            _emit_transfer(tid, seq, "up", label, done, length, ema_spd, "error")
            self.send_error(499)
            return
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"ok")
        seq += 1
        _emit_transfer(tid, seq, "up", label, length, length, length / max(0.05, time.monotonic() - t0), "done")


class _ReuseServer(socketserver.ThreadingTCPServer):
    allow_reuse_address = True


def cmd_drop_serve(_args) -> None:
    DROP_STATE_DIR.mkdir(parents=True, exist_ok=True)
    DROP_PID_FILE.write_text(str(os.getpid()), encoding="utf-8")
    with _ReuseServer(("0.0.0.0", DROP_PORT), _DropHandler) as httpd:
        httpd.serve_forever()


def cmd_drop_start(_args) -> None:
    if not _drop_running():
        DROP_STATE_DIR.mkdir(parents=True, exist_ok=True)
        subprocess.Popen(
            ["python3", str(Path(__file__).resolve()), "drop-serve"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        import time
        for _ in range(15):
            if _drop_running():
                break
            time.sleep(0.1)
    print(json.dumps(_drop_status_dict(), ensure_ascii=False))


def cmd_drop_stop(_args) -> None:
    if DROP_PID_FILE.exists():
        try:
            pid = int(DROP_PID_FILE.read_text().strip())
            os.kill(pid, 15)
        except Exception:
            pass
        DROP_PID_FILE.unlink(missing_ok=True)
    print(json.dumps(_drop_status_dict(), ensure_ascii=False))


def cmd_drop_pick(_args) -> None:
    r = subprocess.run(
        ["zenity", "--file-selection", "--multiple", "--separator=\n", "--title=Share to iPhone (Phone Drop)"],
        capture_output=True,
        text=True,
        timeout=120,
    )
    if r.returncode == 0 and r.stdout.strip():
        picked = [ln.strip() for ln in r.stdout.splitlines() if ln.strip() and os.path.isfile(ln.strip())]
        if picked:
            cur = _read_share()
            for p in picked:
                if p not in cur:
                    cur.append(p)
            _write_share(cur[:12])
            if not _drop_running():
                cmd_drop_start(_args)
            subprocess.Popen(
                ["qs", "-c", "jimmy", "ipc", "call", "notch", "openPage", "drop"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            return
    print(json.dumps(_drop_status_dict(), ensure_ascii=False))


def cmd_drop_mode(args) -> None:
    if args.mode in ("tailscale", "lan"):
        DROP_STATE_DIR.mkdir(parents=True, exist_ok=True)
        DROP_MODE_FILE.write_text(args.mode, encoding="utf-8")
    print(json.dumps(_drop_status_dict(), ensure_ascii=False))


def cmd_drop_clear(_args) -> None:
    _write_share([])
    print(json.dumps(_drop_status_dict(), ensure_ascii=False))


def cmd_drop_status(_args) -> None:
    print(json.dumps(_drop_status_dict(), ensure_ascii=False))


def main() -> None:
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("drop-serve")
    sub.add_parser("drop-start")
    sub.add_parser("drop-stop")
    sub.add_parser("drop-pick")
    sub.add_parser("drop-clear")
    sub.add_parser("drop-status")
    pm = sub.add_parser("drop-mode")
    pm.add_argument("mode", choices=["tailscale", "lan"])

    args = parser.parse_args()
    dispatch = {
        "drop-serve": cmd_drop_serve,
        "drop-start": cmd_drop_start,
        "drop-stop": cmd_drop_stop,
        "drop-pick": cmd_drop_pick,
        "drop-clear": cmd_drop_clear,
        "drop-status": cmd_drop_status,
        "drop-mode": cmd_drop_mode,
    }
    dispatch[args.cmd](args)


if __name__ == "__main__":
    main()
