#!/usr/bin/env python3
import argparse
import os
import re
import struct
import subprocess
import sys


def frames_to_text(data: bytes) -> str:
    i = 0
    out = bytearray()
    while i + 5 <= len(data):
        tag = data[i]
        size = struct.unpack_from("<I", data, i + 1)[0]
        i += 5
        if i + size > len(data):
            break
        payload = data[i : i + size]
        i += size
        if tag in (1, 14, 15):
            out.extend(payload)
    return out.decode("utf-8", errors="backslashreplace")


def probe_script(query: str | None, split: bool) -> str:
    if split:
        prefix = "printf '\\033['\nsleep 0.05\nprintf 'c'"
    else:
        assert query is not None
        prefix = f"printf '{query}'"
    return f"""{prefix}
IFS= read -r -s -n 64 -t 2 resp || true
printf '\nRESP_HEX='
printf '%s' "$resp" | od -An -tx1 | tr -d ' \\n'
printf '\nDONE\n'
""".strip()


def extract_hex(text: str) -> str | None:
    matches = re.findall(r"RESP_HEX=([0-9a-f]*)", text)
    return matches[-1] if matches else None


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--mode", choices=["run", "control"], required=True)
    parser.add_argument("--session", required=True)
    parser.add_argument("--query")
    parser.add_argument("--split", action="store_true")
    parser.add_argument("--expect", required=True)
    args = parser.parse_args()

    zmx = os.environ["ZMX"]
    env = os.environ.copy()
    env.setdefault("SHELL", "/bin/bash")
    script = probe_script(args.query, args.split)
    if args.mode == "control":
        cmd = [zmx, "control", "--rows", "24", "--cols", "80", args.session, "bash", "-lc", script]
    else:
        cmd = [zmx, "run", args.session, "bash", "-lc", script]
    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env, timeout=8, check=False)
    text = frames_to_text(proc.stdout) if args.mode == "control" else proc.stdout.decode("utf-8", errors="backslashreplace")
    if proc.stderr:
        text += "\n[stderr]\n" + proc.stderr.decode("utf-8", errors="replace")
    got = extract_hex(text)
    print(text)
    print(f"GOT_HEX={got!r}")
    return 0 if got == args.expect else 1


if __name__ == "__main__":
    raise SystemExit(main())
