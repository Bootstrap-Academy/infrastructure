"""Exercise the locations of the browser game through the real Nginx.

The evaluated http block, the backend vhost's server block and the locations are used as they are, with the
compression settings of the hosts around them; only the TLS listener, the storage root and the backend behind
`location /` are local fixtures. Field values are read one by one, before a client can join duplicates.
"""

import argparse
import hashlib
import http.client
import json
import os
import socket
import ssl
import subprocess
import tempfile
import time
from pathlib import Path

import brotli


BACKEND = b"backend"
TYPES = {
    "index.html": "text/html",
    "sw.js": "text/javascript",
    "wasm-manifest.json": "application/json",
    "splash.jpg": "image/jpeg",
    "favicon.ico": "image/x-icon",
    "NOTICES.txt": "text/plain",
    "Game/Binaries/Wasm/Game.js": "text/javascript",
    "Game/Binaries/Wasm/Game.wasm": "application/wasm",
    "Game/Content/Paks/Game.pak": "application/octet-stream",
    "Game/Content/Paks/Game.ucas": "application/octet-stream",
    "Game/Content/Paks/Game.utoc": "application/octet-stream",
    "Engine/Content/Table.bin": "application/octet-stream",
}
# Written beside their file by the packaging of the engine.
COMPRESSED = {"index.html", "sw.js", "Game/Binaries/Wasm/Game.wasm", "Game/Content/Paks/Game.utoc"}
WASM = "Game/Binaries/Wasm/Game.wasm"
UCAS = "Game/Content/Paks/Game.ucas"
HEADERS = {
    "Cross-Origin-Opener-Policy": "same-origin",
    "Cross-Origin-Embedder-Policy": "require-corp",
    "Cross-Origin-Resource-Policy": "same-origin",
    "Cache-Control": "no-cache",
    "X-Robots-Tag": "noindex",
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "origin-when-cross-origin",
    "Strict-Transport-Security": "max-age=31536000; includeSubdomains; preload",
    "Alt-Svc": "clear",
}
COMPRESSION = """
    brotli on; brotli_static on; brotli_comp_level 5; brotli_min_length 256; brotli_types *;
    gzip on; gzip_static on; gzip_vary on; gzip_min_length 256; gzip_proxied any; gzip_types *;
"""


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def install(root, release):
    """A release as the publisher leaves it: its folder and hard links named by SHA-1."""
    files = {}
    for name in TYPES:
        data = f"{release} {name}\n".encode() * 200
        path = root / "releases" / release / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        kept = root / "by-sha1" / (hashlib.sha1(data).hexdigest() + path.suffix)
        kept.parent.mkdir(exist_ok=True)
        os.link(path, kept)
        if name in COMPRESSED:
            Path(f"{path}.br").write_bytes(brotli.compress(data))
            os.link(f"{path}.br", f"{kept}.br")
        files[name] = data
    return files


def switch(root, release):
    (root / "next").symlink_to(f"releases/{release}")
    os.replace(root / "next", root / "current")


def run(args):
    fixture = json.loads(args.fixture.read_text())
    results = []
    with tempfile.TemporaryDirectory(prefix="browser-game-") as temporary:
        root = Path(temporary)
        content = root / "content"
        old, new = install(content, "one"), install(content, "two")
        switch(content, "one")
        secret = root / "secret.txt"
        secret.write_bytes(b"outside")
        release = content / "releases" / "one"
        (release / "linked.txt").symlink_to(secret)
        (release / "folder").symlink_to(root)
        (release / ".hidden.txt").write_bytes(b"hidden")
        secret_copy = root / "secret.br"
        secret_copy.write_bytes(brotli.compress(b"outside"))
        (release / "NOTICES.txt.br").symlink_to(secret_copy)
        kept_link = hashlib.sha1(b"link").hexdigest()
        (content / "by-sha1" / f"{kept_link}.txt").symlink_to(secret)
        subprocess.run(
            ["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", "/CN=localhost",
             "-keyout", str(root / "key.pem"), "-out", str(root / "cert.pem")],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        port = free_port()
        config = root / "nginx.conf"
        config.write_text(
            f"""
            daemon off;
            master_process off;
            pid {root}/nginx.pid;
            error_log {root}/error.log;
            events {{}}
            http {{
                include {args.mime_types};
                client_body_temp_path {root}/client-body;
                proxy_temp_path {root}/proxy;
                fastcgi_temp_path {root}/fastcgi;
                uwsgi_temp_path {root}/uwsgi;
                scgi_temp_path {root}/scgi;
                {COMPRESSION}
                {fixture['http'].replace('@RUNTIME@', temporary)}
                server {{
                    listen 127.0.0.1:{port} ssl;
                    ssl_certificate {root}/cert.pem;
                    ssl_certificate_key {root}/key.pem;
                    {fixture['server']}
                    location = /spiel {{ return {fixture['redirect']}; }}
                    location ^~ /spiel/ {{ root {content}; {fixture['game']} }}
                    location = /_spiel-raw {{ root {content}; {fixture['raw']} }}
                    location = /_spiel-packed {{ root {content}; {fixture['packed']} }}
                    location / {{ return 200 '{BACKEND.decode()}'; }}
                }}
            }}
        """
        )
        command = [str(args.nginx), "-e", "stderr", "-p", temporary + "/", "-c", str(config)]
        subprocess.run([*command, "-t"], check=True)
        nginx = subprocess.Popen(command)
        try:
            for _attempt in range(100):
                if nginx.poll() is not None:
                    raise AssertionError((root / "error.log").read_text())
                try:
                    with socket.create_connection(("127.0.0.1", port), timeout=0.1):
                        break
                except OSError:
                    time.sleep(0.02)
            else:
                raise AssertionError("Nginx did not open the fixture listener")

            def request(path, method="GET", headers=None):
                # The only unverified certificate is this process's local fixture.
                connection = http.client.HTTPSConnection(
                    "127.0.0.1", port, context=ssl._create_unverified_context(), timeout=5
                )
                connection.request(method, path, headers={"Accept-Encoding": "identity", **(headers or {})})
                response = connection.getresponse()
                body = response.read()
                connection.close()
                return response.status, response.headers, body

            def served(label, path, expected, mime, status=200, **kwargs):
                actual, fields, body = request(path, **kwargs)
                assert actual == status, (label, actual)
                assert body == expected, (label, body[:80])
                for field, value in HEADERS.items():
                    assert fields.get_all(field) == [value], (label, field, fields.get_all(field))
                for field in ("Access-Control-Allow-Origin", "Access-Control-Allow-Headers",
                              "Access-Control-Allow-Methods", "Set-Cookie", "Location"):
                    assert fields.get_all(field) is None, (label, field, fields.get_all(field))
                if mime:
                    assert fields.get_all("Content-Type") == [mime], (label, fields.get_all("Content-Type"))
                results.append({"case": label, "status": actual})
                return fields

            def refused(label, path, status=404, **kwargs):
                actual, fields, body = request(path, **kwargs)
                assert actual == status, (label, actual)
                assert body != BACKEND, (label, "reached the backend")
                for text in (b"outside", b"hidden", b"<a href"):
                    assert text not in body, (label, body[:200])
                results.append({"case": label, "status": actual})

            served("entry", "/spiel/", old["index.html"], "text/html")
            served("entry with a query", "/spiel/?harness=1", old["index.html"], "text/html")
            for name, mime in TYPES.items():
                fields = served(name, f"/spiel/{name}", old[name], mime)
                assert fields.get("Content-Encoding") is None, name
                assert fields.get("Content-Length") == str(len(old[name])), name
                # Browsers offer both; only a copy made at packaging time may answer.
                actual, fields, body = request(f"/spiel/{name}", headers={"Accept-Encoding": "gzip, deflate, br"})
                encoding = fields.get("Content-Encoding")
                assert actual == 200 and encoding == ("br" if name in COMPRESSED else None), (name, encoding)
                assert (brotli.decompress(body) if encoding else body) == old[name], name
                assert fields.get_all("Content-Type") == [mime], (name, fields.get_all("Content-Type"))
                assert fields.get_all("Cross-Origin-Embedder-Policy") == ["require-corp"], name
                results.append({"case": f"{name} for a browser", "status": actual})

            for name in (WASM, UCAS):
                size = len(old[name])
                for encodings in ("identity", "gzip, deflate, br"):
                    headers = {"Range": "bytes=5-104", "Accept-Encoding": encodings}
                    fields = served(f"range of {name}, {encodings}", f"/spiel/{name}", old[name][5:105], TYPES[name],
                                    status=206, headers=headers)
                    assert fields.get("Content-Range") == f"bytes 5-104/{size}", fields.get("Content-Range")
                    assert fields.get("Content-Encoding") is None, fields.get("Content-Encoding")
                actual, fields, _body = request(f"/spiel/{name}", headers={"Range": f"bytes={size}-"})
                assert actual == 416 and fields.get("Content-Range") == f"bytes */{size}", (actual, fields.items())
                assert fields.get_all("Cross-Origin-Resource-Policy") == ["same-origin"], fields.items()
                results.append({"case": f"range past the end of {name}", "status": actual})
            served("HEAD", f"/spiel/{UCAS}", b"", TYPES[UCAS], method="HEAD")
            etag = request(f"/spiel/{UCAS}")[1]["ETag"]
            served("revalidation", f"/spiel/{UCAS}", b"", None, status=304, headers={"If-None-Match": etag})

            refused("missing file", "/spiel/missing.js")
            refused("no listing", "/spiel/Game/")
            refused("folder without slash", "/spiel/Game")
            refused("compressed copy by name", f"/spiel/{WASM}.br")
            refused("range of a compressed copy", f"/spiel/{WASM}.br", headers={"Range": "bytes=0-1"})
            refused("hidden name", "/spiel/.hidden.txt")
            refused("range of a hidden name", "/spiel/.hidden.txt", headers={"Range": "bytes=0-1"})
            refused("other folders of the root", "/spiel/releases/two/index.html")
            refused("answers from outside", "/_spiel-raw")
            refused("compressed answers from outside", "/_spiel-packed")
            for headers in ({}, {"Accept-Encoding": "br"}, {"Range": "bytes=0-1"}):
                refused(f"link out of the release {headers}", "/spiel/linked.txt", headers=headers)
                refused(f"linked folder {headers}", "/spiel/folder/secret.txt", headers=headers)
                refused(f"link among the kept files {headers}", f"/spiel/missing.txt?v={kept_link}", headers=headers)
            _status, fields, body = request("/spiel/NOTICES.txt", headers={"Accept-Encoding": "br"})
            assert body == old["NOTICES.txt"] and fields.get("Content-Encoding") is None, "linked compressed copy"
            for path in ("/spiel/%2e%2e%2fsecret.txt", "/spiel/..%2f..%2fsecret.txt", "/spiel/%252e%252e/secret.txt"):
                # Nginx resolves the path first; what leaves /spiel/ is the backend's, what stays is not found.
                status, _fields, body = request(path)
                assert (status, body) == (200, BACKEND) or status in (400, 404), (path, status)
                assert b"outside" not in body, path
                results.append({"case": f"way out {path}", "status": status})
            for method in ("POST", "PUT", "DELETE"):
                refused(method, "/spiel/", status=403, method=method)
                refused(f"{method} with a range", "/spiel/", status=403, method=method, headers={"Range": "bytes=0-1"})
            # The host has always answered OPTIONS itself, for every path.
            actual, _fields, body = request("/spiel/", method="OPTIONS")
            assert (actual, body) == (200, b""), (actual, body)
            for query in ("", "?harness=1"):
                actual, fields, body = request(f"/spiel{query}")
                assert actual == 308 and fields["Location"].endswith(f"/spiel/{query}"), (actual, fields.items())

            # A switch is one rename: no reload, and a tab opened before it keeps the files it asks for by SHA-1.
            digest = hashlib.sha1(old[WASM]).hexdigest()
            switch(content, "two")
            served("entry after the switch", "/spiel/", new["index.html"], "text/html")
            served("file after the switch", f"/spiel/{WASM}", new[WASM], TYPES[WASM])
            served("open tab", f"/spiel/{WASM}?v={digest}", old[WASM], TYPES[WASM])
            served("range of an open tab", f"/spiel/{WASM}?v={digest}", old[WASM][3:9], TYPES[WASM], status=206,
                   headers={"Range": "bytes=3-8", "Accept-Encoding": "br"})
            _status, fields, body = request(f"/spiel/{WASM}?v={digest}", headers={"Accept-Encoding": "br"})
            assert fields.get("Content-Encoding") == "br" and brotli.decompress(body) == old[WASM], fields.items()
            # A kept file without a compressed copy never borrows the one of the current release.
            name = "Game/Content/Paks/Game.utoc"
            digest = hashlib.sha1(old[name]).hexdigest()
            (content / "by-sha1" / f"{digest}.utoc.br").unlink()
            served("kept file without a copy", f"/spiel/{name}?v={digest}", old[name], TYPES[name],
                   headers={"Accept-Encoding": "br"})
            served("unknown SHA-1", f"/spiel/{WASM}?v={'0' * 40}", new[WASM], TYPES[WASM])
            served("no SHA-1", f"/spiel/{WASM}?v=../../secret", new[WASM], TYPES[WASM])
            switch(content, "one")
            served("back again", "/spiel/", old["index.html"], "text/html")

            for path in ("/control", "/spielen", "/spiel-anders/"):
                status, fields, body = request(path, headers={"Origin": "https://test.bootstrap.academy"})
                assert status == 200 and body == BACKEND, (path, status, body)
                assert fields.get_all("Access-Control-Allow-Origin") == ["https://test.bootstrap.academy"], fields.items()
                assert fields.get_all("Alt-Svc") == ['h3=":443"; ma=86400'], fields.items()
                for field in ("Cross-Origin-Opener-Policy", "Cross-Origin-Embedder-Policy",
                              "Cross-Origin-Resource-Policy", "X-Robots-Tag", "Cache-Control"):
                    assert fields.get_all(field) is None, (path, field)
                results.append({"case": f"{path} unchanged", "status": status})
        finally:
            nginx.terminate()
            nginx.wait(timeout=10)
    args.output.write_text(json.dumps({"passed": True, "cases": results}, indent=2) + "\n")
    print(f"{len(results)} real Nginx response checks passed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--nginx", type=Path, required=True)
    parser.add_argument("--mime-types", type=Path, required=True)
    parser.add_argument("--fixture", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    run(parser.parse_args())
