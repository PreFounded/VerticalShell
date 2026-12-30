#!/usr/bin/env python3
"""A keyboard for the sandbox: raw zwp_virtual_keyboard_v1 client with a real US keymap, so the
compositor's own binds see true presses and releases (wtype's made-up keymap doesn't trigger them).
  sandbox.sh run NAME python3 tests/notch/kbd.py down super tap backslash wait 0.3 tap backslash up super
Refuses to run outside a sandbox, so it can never type into the real session."""
import os, re, socket, struct, subprocess, sys, tempfile, time

if os.environ.get("VERTICALSHELL_SANDBOX") != "1" or not os.environ.get("XDG_RUNTIME_DIR", "").startswith("/tmp/bst-"):
    sys.exit("kbd.py only runs inside tests/notch/sandbox.sh run")
codes = {n.lower(): int(c) for n, c in re.findall(r"#define KEY_(\w+)\s+(\d+)", open("/usr/include/linux/input-event-codes.h").read())}
codes.update(super=125, shift=42, ctrl=29, alt=56, back=codes["backspace"])
MODS = {125: 0x40, 42: 1, 29: 4, 56: 8}
s = socket.socket(socket.AF_UNIX)
s.connect(os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ["WAYLAND_DISPLAY"]))


def send(obj, op, body=b"", fd=None):
    msg = struct.pack("<II", obj, (8 + len(body)) << 16 | op) + body
    if fd is None:
        s.sendall(msg)
    else:
        socket.send_fds(s, [msg], [fd])


def wstr(t):
    b = t.encode() + b"\0"
    return struct.pack("<I", len(b)) + b + b"\0" * (-len(b) % 4)


def sync(cb, on=lambda *a: None):
    send(1, 0, struct.pack("<I", cb))
    buf = b""
    while True:
        buf += s.recv(65536)
        while len(buf) >= 8:
            o, x = struct.unpack("<II", buf[:8])
            if len(buf) < x >> 16:
                break
            body, buf = buf[8:x >> 16], buf[x >> 16:]
            if o == 1 and x & 0xffff == 0:
                sys.exit(f"wayland error {body!r}")
            if o == cb:
                return
            on(o, x & 0xffff, body)


found = {}


def reg(o, op, b):
    if o == 2 and op == 0:
        name, n = struct.unpack("<II", b[:8])
        found[b[8:8 + n - 1].decode()] = name


send(1, 1, struct.pack("<I", 2))
sync(3, reg)
for i, g in ((4, "wl_seat"), (5, "zwp_virtual_keyboard_manager_v1")):
    send(2, 0, struct.pack("<I", found[g]) + wstr(g) + struct.pack("<II", 1, i))
send(5, 0, struct.pack("<II", 4, 6))
km = subprocess.run(["xkbcli", "compile-keymap", "--layout", "us"], capture_output=True, check=True).stdout + b"\0"
f = tempfile.TemporaryFile()
f.write(km); f.flush()
send(6, 0, struct.pack("<II", 1, len(km)), f.fileno())
sync(7)
time.sleep(0.15)
mods = 0


def key(name, down):
    global mods
    c = codes[name]
    send(6, 1, struct.pack("<III", int(time.monotonic() * 1000) & 0xffffffff, c, down))
    if c in MODS:
        mods = mods | MODS[c] if down else mods & ~MODS[c]
        send(6, 2, struct.pack("<IIII", mods, 0, 0, 0))


a, cb = sys.argv[1:], 8
while a:
    c = a.pop(0)
    if c == "wait":
        time.sleep(float(a.pop(0)))
    elif c in ("down", "up"):
        key(a.pop(0), int(c == "down"))
    elif c == "tap":
        k = a.pop(0)
        key(k, 1); time.sleep(0.03); key(k, 0); time.sleep(0.03)
    else:
        sys.exit(f"unknown: {c}")
    sync(cb); cb += 1
time.sleep(0.05)
