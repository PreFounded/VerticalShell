#!/usr/bin/env python3
"""A pointer for the sandbox: raw zwlr_virtual_pointer_v1 client, no dependencies.
  sandbox.sh run NAME python3 tests/notch/ptr.py 2560x1440 move 120 900 click wait 0.4 wheel 2 press release
Refuses to run outside a sandbox, so it can never move the real pointer."""
import os, socket, struct, sys, time

if os.environ.get("VERTICALSHELL_SANDBOX") != "1" or not os.environ.get("XDG_RUNTIME_DIR", "").startswith("/tmp/bst-"):
    sys.exit("ptr.py only runs inside tests/notch/sandbox.sh run")
W, H = map(int, sys.argv[1].split("x"))
s = socket.socket(socket.AF_UNIX)
s.connect(os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ["WAYLAND_DISPLAY"]))


def send(obj, op, body=b""):
    s.sendall(struct.pack("<II", obj, (8 + len(body)) << 16 | op) + body)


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
M = "zwlr_virtual_pointer_manager_v1"
send(2, 0, struct.pack("<I", found[M]) + wstr(M) + struct.pack("<II", 1, 4))
send(4, 0, struct.pack("<II", 0, 5))
ms = lambda: int(time.monotonic() * 1000) & 0xffffffff
frame = lambda: send(5, 4)


def button(down):
    send(5, 2, struct.pack("<III", ms(), 0x110, down)); frame()


a = sys.argv[2:]
cb = 6
while a:
    c = a.pop(0)
    if c == "move":
        x, y = int(a.pop(0)), int(a.pop(0))
        for d in (1, 0):        # two events, so hover handlers see motion
            send(5, 1, struct.pack("<IIIII", ms(), x - d, y, W, H)); frame()
    elif c == "press": button(1)
    elif c == "release": button(0)
    elif c == "click": button(1); time.sleep(0.06); button(0)
    elif c == "wheel":
        n = int(a.pop(0))
        for _ in range(abs(n)):
            k = 1 if n > 0 else -1
            send(5, 5, struct.pack("<I", 0))
            send(5, 7, struct.pack("<IIii", ms(), 0, 15 * 256 * k, k)); frame()
            time.sleep(0.05)
    elif c == "wait": time.sleep(float(a.pop(0)))
    sync(cb)
    cb += 1
