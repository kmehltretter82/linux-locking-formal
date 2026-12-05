#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Extract files that a P3.2.2 guest printed between serial markers.

The guest prints
    === P322_FILE_BEGIN name=<n> bytes=<b> sha256=<h> ===
    <the file, verbatim>
    === P322_FILE_END name=<n> ===
with console printk turned off (dmesg -n 1).  The serial line adds a CR
before each LF; it is removed, and nothing else is changed.  A file is
written only if its size and SHA-256 equal the values the guest computed
from its own copy, so the result is byte-for-byte that copy.

dmesg -n 1 does not hold back KERN_EMERG messages.  If the body does not
match, every kernel message that the console wrote into it (a complete
"[ <sec>.<usec>] <text>" CR LF) is taken out and the check is repeated; the
file is written only if size and SHA-256 then match, and each removed
message is printed.

usage: extract_serial_files.py <boot.log> <outdir>
"""
import hashlib
import re
import sys
from pathlib import Path

PRINTK = re.compile(rb"\[ *\d+\.\d{6}\] [^\r\n]*\r\n")
BEGIN = re.compile(rb"^=== P322_FILE_BEGIN name=(\S+) bytes=(\d+) sha256=([0-9a-f]{64}) ===$")


def main() -> int:
    log, outdir = Path(sys.argv[1]), Path(sys.argv[2])
    outdir.mkdir(parents=True, exist_ok=True)
    lines = log.read_bytes().split(b"\n")
    i, bad, done = 0, 0, 0
    while i < len(lines):
        m = BEGIN.match(lines[i].rstrip(b"\r"))
        if not m:
            i += 1
            continue
        name, size, digest = m.group(1).decode(), int(m.group(2)), m.group(3).decode()
        end = b"=== P322_FILE_END name=" + m.group(1) + b" ==="
        j = i + 1
        while j < len(lines) and lines[j].rstrip(b"\r") != end:
            j += 1
        if j == len(lines):
            print(f"{name}: no end marker")
            bad += 1
            break
        raw = b"\n".join(lines[i + 1:j]) + b"\n"
        body = raw.replace(b"\r\n", b"\n")
        got = hashlib.sha256(body).hexdigest()
        if len(body) != size or got != digest:
            removed = PRINTK.findall(raw)
            if removed:
                body = PRINTK.sub(b"", raw).replace(b"\r\n", b"\n")
                got = hashlib.sha256(body).hexdigest()
                for r in removed:
                    print(f"{name}: removed console message {r!r}")
        if len(body) != size or got != digest:
            print(f"{name}: MISMATCH bytes {len(body)}/{size} sha256 {got}/{digest}")
            bad += 1
        else:
            (outdir / name).write_bytes(body)
            print(f"{name}: OK bytes={size} sha256={digest}")
            done += 1
        i = j + 1
    print(f"extracted={done} failed={bad}")
    return 1 if bad or not done else 0


if __name__ == "__main__":
    raise SystemExit(main())
