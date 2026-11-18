#!/usr/bin/env python3
"""Fake Xtream Codes panel for local testing. Login: demo / demo.

    python3 tools/fake_xtream.py [port]     # default 8080

From the Android emulator the server is http://10.0.2.2:8080. Streams redirect to public HLS test
videos (VOD, not live), which is enough to exercise the player, zapping and multi-view.
"""
import json
import sys
import time
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

USER, PASS = "demo", "demo"
STREAMS = [
    "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8",
    "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_ts/master.m3u8",
    "https://test-streams.mux.dev/tos_ismc/main.m3u8",
    "https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.ism/.m3u8",
]
CATEGORIES = [("1", "Sports"), ("2", "News"), (3, "Movies")]  # int id on purpose: real panels mix types
# Channels go in the first three. Real panels have dozens of categories, so add empty ones until the rail scrolls.
CATEGORIES += [(str(100 + i), f"More {i}") for i in range(1, 23)]
SHOWS = [  # (title, description); the Bruins pair mirrors a real search: one title match, one description-only match
    ("Morning Show", "Coffee, weather and headlines."),
    ("Live: Football", "Sunday football, live."),
    ("Evening News", "The day's top stories."),
    ("Documentary", "Life on a coral reef."),
    ("NHL: Boston Bruins at Florida Panthers", "Hockey from Sunrise, Florida."),
    ("Sports Tonight", "Scores and highlights, including the Bruins game."),
    ("Late Movie", "A classic film."),
]


def channels():
    out = []
    for i in range(1, 41):
        cat = CATEGORIES[i % 3][0]
        out.append({
            "num": i, "name": f"Channel {i}", "stream_type": "live", "stream_id": str(1000 + i),
            "stream_icon": "", "epg_channel_id": f"ch{i}.fake" if i % 7 else "",  # every 7th has no EPG
            "category_id": cat, "tv_archive": 0,
        })
    return out


def xmltv():
    now = int(time.time()) // 1800 * 1800
    fmt = lambda t: datetime.fromtimestamp(t, timezone.utc).strftime("%Y%m%d%H%M%S +0000")
    parts = ['<?xml version="1.0" encoding="UTF-8"?><tv>']
    for c in channels():
        if c["epg_channel_id"]:
            parts.append(f'<channel id="{c["epg_channel_id"]}"><display-name>{c["name"]}</display-name></channel>')
    for c in channels():
        cid, t = c["epg_channel_id"], now - 7200
        if not cid:
            continue
        n = c["num"]
        while t < now + 36 * 3600:
            dur = (30, 60, 90)[(t // 1800 + n) % 3] * 60
            title, desc = SHOWS[(t // 1800 + n) % len(SHOWS)]
            parts.append(f'<programme start="{fmt(t)}" stop="{fmt(t + dur)}" channel="{cid}">'
                         f'<title lang="en">{title}</title><desc>{desc}</desc></programme>')
            t += dur
    parts.append("</tv>")
    return "".join(parts).encode()


class Handler(BaseHTTPRequestHandler):
    def send(self, code, body=b"", ctype="application/json", headers=()):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        for k, v in headers:
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        url = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(url.query).items()}
        authed = q.get("username") == USER and q.get("password") == PASS
        if url.path == "/player_api.php":
            if not authed:
                return self.send(200, json.dumps({"user_info": {"auth": 0}}).encode())
            action = q.get("action")
            if action == "get_live_categories":
                data = [{"category_id": i, "category_name": n, "parent_id": 0} for i, n in CATEGORIES]
            elif action == "get_live_streams":
                data = channels()
            else:
                data = {
                    "user_info": {"username": USER, "auth": 1, "status": "Active",
                                  "exp_date": str(int(time.time()) + 86400 * 30), "max_connections": "4",
                                  "active_cons": "0", "allowed_output_formats": ["m3u8", "ts"]},
                    "server_info": {"url": "10.0.2.2", "port": "8080", "server_protocol": "http",
                                    "timestamp_now": int(time.time()), "timezone": "UTC"},
                }
            return self.send(200, json.dumps(data).encode())
        if url.path == "/xmltv.php":
            return self.send(200 if authed else 401, xmltv() if authed else b"", "application/xml")
        parts = url.path.strip("/").split("/")  # live/user/pass/id.ext
        if len(parts) == 4 and parts[0] == "live" and parts[1] == USER and parts[2] == PASS:
            sid, ext = parts[3].rsplit(".", 1)
            if ext != "m3u8":
                return self.send(404, b"ts not available in fake server", "text/plain")
            return self.send(302, headers=[("Location", STREAMS[int(sid) % len(STREAMS)])])
        self.send(404, b"not found", "text/plain")

    def log_message(self, fmt, *args):
        sys.stderr.write("%s\n" % (fmt % args).split("?")[0])  # drop query strings (credentials)


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8080
    print(f"Fake Xtream on http://127.0.0.1:{port}  (emulator: http://10.0.2.2:{port}, login demo/demo)")
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
