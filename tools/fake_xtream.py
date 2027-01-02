#!/usr/bin/env python3
"""Fake Xtream Codes panel for local testing. Login: demo / demo.

    python3 tools/fake_xtream.py [port]     # default 8080

From the Android emulator the server is http://10.0.2.2:8080. Streams redirect to public HLS test
videos (VOD, not live), which is enough to exercise the player, zapping and multi-view.

On Demand has 60,000 movies and 6,000 series, to test big lists. They all redirect to a few short public clips,
except the movie "Spider-Man: Road 81", whose file is missing.
"""
import json
import struct
import sys
import time
import zlib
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

CLIPS = {  # by container_extension
    "mp4": "https://media.w3.org/2010/05/sintel/trailer.mp4",
    "mkv": "https://test-videos.co.uk/vids/bigbuckbunny/mkv/720/Big_Buck_Bunny_720_10s_1MB.mkv",
}
SERVICES = ["Netflix", "Prime Video", "Disney+", "Apple TV+", "Crave", "Paramount+", "Action", "Comédie", "Horror", "Kids"]
VOD_CATEGORIES = [(str(500 + i), f"{SERVICES[i % 10]} {2026 - i // 10}") for i in range(40)]
SERIES_CATEGORIES = [(str(700 + i), f"{SERVICES[i % 10]} Series") for i in range(10)] + [("799", "Empty")]
ADJECTIVES = ["Silent", "Crimson", "Lost", "Été", "Spider-Man:", "Broken", "Golden"]
NOUNS = ["Harbour", "Signal", "Winter", "Kingdom", "Road", "Protocol", "River", "Heist", "Garden", "Orbit", "Letter"]


def vod_name(i):
    return f"{ADJECTIVES[i % 7]} {NOUNS[i % 11]} {i}"


def movies(cat):
    for i in range(60000):
        c = VOD_CATEGORIES[i % 40][0]
        if cat in (None, c):
            yield {"num": i, "name": vod_name(i), "stream_type": "movie", "stream_id": 10000 + i, "category_id": c,
                   "stream_icon": f"{{base}}/poster/{i}.png" if i % 9 else "", "rating": str(i % 100 / 10),
                   "container_extension": "mkv" if i % 5 == 1 else "mp4", "added": "1700000000"}


def series(cat):
    for i in range(6000):
        c = SERIES_CATEGORIES[i % 10][0]
        if cat in (None, c):
            yield {"num": i, "name": f"The {vod_name(i)} Show", "series_id": str(i + 1), "category_id": c, "cover": f"{{base}}/poster/{i}.png",
                   "plot": "A plot.", "rating": i % 10, "backdrop_path": [f"{{base}}/poster/{i}.png"]}


def info(i):
    return {"plot": "Someone finds something, and it changes everything. " * 4, "genre": "Drama, Mystery", "releasedate": "2021-05-01",
            "duration_secs": 52, "backdrop_path": [f"{{base}}/poster/{i}.png"]}


def series_info():
    episodes = {str(s): [{"id": str(s * 100 + e), "episode_num": e, "title": f"Chapter {e}", "season": s, "container_extension": "mkv" if e == 2 else "mp4",
                          "info": {"plot": "Things happen.", "duration_secs": 52}} for e in range(1, 9 if s == 1 else 4)] for s in (1, 2, 3)}
    return {"seasons": [], "info": info(3), "episodes": episodes}


def poster(i):
    """A flat 2x3 PNG, coloured by [i]."""
    row = b"\0" + bytes((40 + i * 37 % 160, 40 + i * 71 % 160, 40 + i * 113 % 160)) * 2
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 2, 3, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(row * 3)) + chunk(b"IEND", b"")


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
            elif action in ("get_vod_categories", "get_series_categories"):
                cats = VOD_CATEGORIES if "vod" in action else SERIES_CATEGORIES
                data = [{"category_id": i, "category_name": n, "parent_id": 0} for i, n in cats]
            elif action in ("get_vod_streams", "get_series"):
                data = list((movies if "vod" in action else series)(q.get("category_id")))
            elif action == "get_vod_info":
                data = {"info": info(int(q["vod_id"])), "movie_data": {}}
            elif action == "get_series_info":
                data = series_info()
            else:
                data = {
                    "user_info": {"username": USER, "auth": 1, "status": "Active",
                                  "exp_date": str(int(time.time()) + 86400 * 30), "max_connections": "4",
                                  "active_cons": "0", "allowed_output_formats": ["m3u8", "ts"]},
                    "server_info": {"url": "10.0.2.2", "port": "8080", "server_protocol": "http",
                                    "timestamp_now": int(time.time()), "timezone": "UTC"},
                }
            return self.send(200, json.dumps(data).replace("{base}", f"http://{self.headers['Host']}").encode())
        if url.path == "/xmltv.php":
            return self.send(200 if authed else 401, xmltv() if authed else b"", "application/xml")
        parts = url.path.strip("/").split("/")  # live/user/pass/id.ext
        if len(parts) == 4 and parts[0] == "live" and parts[1] == USER and parts[2] == PASS:
            sid, ext = parts[3].rsplit(".", 1)
            if ext != "m3u8":
                return self.send(404, b"ts not available in fake server", "text/plain")
            return self.send(302, headers=[("Location", STREAMS[int(sid) % len(STREAMS)])])
        if len(parts) == 4 and parts[0] in ("movie", "series") and parts[1] == USER and parts[2] == PASS:
            if parts[3] == "10081.mkv":
                return self.send(404, b"not found", "text/plain")
            return self.send(302, headers=[("Location", CLIPS[parts[3].rsplit(".", 1)[1]])])
        if len(parts) == 2 and parts[0] == "poster":
            return self.send(200, poster(int(parts[1].split(".")[0])), "image/png")
        self.send(404, b"not found", "text/plain")

    def log_message(self, fmt, *args):
        sys.stderr.write("%s\n" % (fmt % args).split("?")[0])  # drop query strings (credentials)


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8080
    print(f"Fake Xtream on http://127.0.0.1:{port}  (emulator: http://10.0.2.2:{port}, login demo/demo)")
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
