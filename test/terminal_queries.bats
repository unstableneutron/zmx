#!/usr/bin/env bats
# Terminal-query behavior for tail-only and control clients.

load test_helper

probe_script() {
  local query="$1"
  cat <<EOF
printf '$query'
IFS= read -r -s -n 64 -t 2 resp || true
printf '\nRESP_HEX='
printf '%s' "\$resp" | od -An -tx1 | tr -d ' \\n'
printf '\nDONE\n'
EOF
}

control_payload_text() {
  python3 -c '
import struct, sys
data = sys.stdin.buffer.read()
i = 0
out = bytearray()
while i + 5 <= len(data):
    tag = data[i]
    size = struct.unpack_from("<I", data, i + 1)[0]
    i += 5
    if i + size > len(data):
        break
    payload = data[i:i + size]
    i += size
    if tag in (1, 14, 15):
        out.extend(payload)
sys.stdout.buffer.write(out)
'
}

run_probe() {
  local session="$1" query="$2"
  timeout 8 env SHELL=/bin/bash "$ZMX" run "$session" bash -lc "$(probe_script "$query")"
}

control_probe() {
  local session="$1" query="$2"
  timeout 8 env SHELL=/bin/bash "$ZMX" control --rows 24 --cols 80 "$session" bash -lc "$(probe_script "$query")" | control_payload_text
}

@test "control: answers DA1 and DA2 terminal queries" {
  run control_probe tq-control-da1 '\033[c'
  [ "$status" -eq 0 ]
  [[ "$output" == *"RESP_HEX=1b5b3f36323b323263"* ]]

  run control_probe tq-control-da2 '\033[>c'
  [ "$status" -eq 0 ]
  [[ "$output" == *"RESP_HEX=1b5b3e313b31303b3063"* ]]
}

@test "control: answers explicit DA1 and DA2 terminal queries" {
  run control_probe tq-da1x '\033[0c'
  [ "$status" -eq 0 ]
  [[ "$output" == *"RESP_HEX=1b5b3f36323b323263"* ]]

  run control_probe tq-da2x '\033[>0c'
  [ "$status" -eq 0 ]
  [[ "$output" == *"RESP_HEX=1b5b3e313b31303b3063"* ]]
}

@test "run: answers DA1 split across PTY output reads" {
  run env ZMX="$ZMX" ZMX_DIR="$ZMX_DIR" python3 "$REPO_DIR/test/terminal_query_probe.py" \
    --mode run --session tq-split --split --expect 1b5b3f36323b323263
  [ "$status" -eq 0 ]
}

@test "control: answers DSR status and CPR cursor queries" {
  run control_probe tq-control-dsr '\033[5n'
  [ "$status" -eq 0 ]
  [[ "$output" == *"RESP_HEX=1b5b306e"* ]]

  run control_probe tq-control-cpr '\033[6n'
  [ "$status" -eq 0 ]
  [[ "$output" =~ RESP_HEX=1b5b[0-9]+3b[0-9]+52 ]]
}

@test "run: detached terminal client does not suppress later DA responses" {
  # A real attach initializes terminal-client state. Ctrl-\ detaches it.
  python3 - "$ZMX" "$ZMX_DIR" <<'PY'
import os, pty, select, subprocess, sys, time
zmx, zmx_dir = sys.argv[1], sys.argv[2]
env = os.environ.copy()
env["ZMX_DIR"] = zmx_dir
master, slave = pty.openpty()
proc = subprocess.Popen([zmx, "attach", "tq-sticky"], stdin=slave, stdout=slave, stderr=slave, env=env, close_fds=True)
os.close(slave)
deadline = time.time() + 2
while time.time() < deadline:
    readable, _, _ = select.select([master], [], [], 0.05)
    if readable:
        try:
            os.read(master, 4096)
        except OSError:
            break
    if proc.poll() is not None:
        break
os.write(master, b"\x1c")
proc.wait(timeout=3)
os.close(master)
PY

  wait_for_session tq-sticky
  run run_probe tq-sticky '\033[c'
  [ "$status" -eq 0 ]
  [[ "$output" == *"RESP_HEX=1b5b3f36323b323263"* ]]
}
