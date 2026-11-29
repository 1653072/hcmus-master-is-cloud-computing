"""Drive a VMware Workstation VM console over its built-in VNC server.

New-LabVm.ps1 enables VNC on 127.0.0.1:<port> (truenas 5911, linux 5912,
windows 5913). The OS installers that cannot be pre-seeded (TrueNAS) or that
wait for a key press (Windows "Press any key to boot from CD", Ubuntu
"Continue with autoinstall?") are driven with this tool.

Usage:
  python vnc_console.py <port> shot <file.png>
  python vnc_console.py <port> keys <key> [<key> ...]     e.g. enter tab space down esc
  python vnc_console.py <port> type "<text>"              types literal text
  python vnc_console.py <port> run <script.txt>           one action per line:
        keys enter down     | type some text | wait 5 | shot file.png
        waitscreen blue 0.5 900   (wait until half the screen is blue, max 900 s; also gray, black)

Needs: pip install vncdotool
"""
import sys
import time

from vncdotool import api

# vncdotool names special keys like 'enter', 'tab', 'esc', 'bsp', 'up', 'down',
# 'left', 'right', 'space', 'f1'..'f12', 'ctrl-alt-del', 'pgdn', 'pgup', 'home', 'end'
PORT = 0
SPECIAL = {"\n": "enter", " ": "space", "\t": "tab"}


# VMware's VNC server maps keys by position on a US keyboard and ignores the
# shifted keysym, so 'A' or '%' must be sent as Shift + the unshifted key.
SHIFTED = dict(zip('~!@#$%^&*()_+{}|:"<>?', "`1234567890-=[]\\;',./"))


def type_text(client, text, delay=0.03):
    for ch in text:
        if ch in SPECIAL:
            client.keyPress(SPECIAL[ch])
        elif ch.isupper() or ch in SHIFTED:
            client.keyDown("shift")
            client.keyPress(ch.lower() if ch.isupper() else SHIFTED[ch])
            client.keyUp("shift")
        else:
            client.keyPress(ch)
        time.sleep(delay)


def raw_screenshot(port, path, timeout=20):
    """Minimal RFB 3.8 client: one full framebuffer update in Raw encoding.

    vncdotool's captureScreen sometimes waits forever on VMware's VNC server, so
    screenshots use this small, timeout-bound implementation instead."""
    import socket
    import struct

    from PIL import Image

    def recv(n):
        buf = b""
        while len(buf) < n:
            chunk = s.recv(n - len(buf))
            if not chunk:
                raise ConnectionError("VNC server closed the connection")
            buf += chunk
        return buf

    s = socket.create_connection(("127.0.0.1", port), timeout=timeout)
    try:
        recv(12)
        s.sendall(b"RFB 003.008\n")
        n = recv(1)[0]
        types = recv(n)
        if 1 not in types:
            raise RuntimeError(f"VNC needs authentication (types {list(types)})")
        s.sendall(b"\x01")
        if struct.unpack(">I", recv(4))[0] != 0:
            raise RuntimeError("VNC security handshake failed")
        s.sendall(b"\x01")  # ClientInit: shared
        w, h = struct.unpack(">HH", recv(4))
        recv(16)  # server pixel format
        recv(struct.unpack(">I", recv(4))[0])  # desktop name
        # SetPixelFormat: 32 bpp, depth 24, little endian, true colour, BGRX
        s.sendall(struct.pack(">BxxxBBBBHHHBBBxxx", 0, 32, 24, 0, 1, 255, 255, 255, 16, 8, 0))
        s.sendall(struct.pack(">BxHi", 2, 1, 0))  # SetEncodings: Raw only
        s.sendall(struct.pack(">BBHHHH", 3, 0, 0, 0, w, h))  # full update request
        img = Image.new("RGB", (w, h))
        while True:
            msg = recv(1)[0]
            if msg == 0:  # FramebufferUpdate
                recv(1)
                nrect = struct.unpack(">H", recv(2))[0]
                done = False
                for _ in range(nrect):
                    x, y, rw, rh, enc = struct.unpack(">HHHHi", recv(12))
                    if enc == 0:
                        data = recv(rw * rh * 4)
                        img.paste(Image.frombytes("RGB", (rw, rh), data, "raw", "BGRX"), (x, y))
                        done = True
                    elif enc == -223:  # DesktopSize: new geometry, ask again
                        w, h = rw, rh
                        img = Image.new("RGB", (w, h))
                        s.sendall(struct.pack(">BBHHHH", 3, 0, 0, 0, w, h))
                if done:
                    break
            elif msg == 2:  # Bell
                continue
            elif msg == 3:  # ServerCutText
                recv(3)
                recv(struct.unpack(">I", recv(4))[0])
            elif msg == 1:  # SetColourMapEntries
                recv(3)
                recv(struct.unpack(">H", recv(2))[0] * 6)
        img.save(path)
    finally:
        s.close()


def screen_fraction(port, color):
    """Fraction of screen pixels close to a colour name: 'blue' (TrueNAS/dialog
    background), 'gray' (dialog boxes) or 'black' (text console)."""
    import os
    import tempfile

    from PIL import Image

    tmp = os.path.join(tempfile.gettempdir(), f"vnc-{port}.png")
    raw_screenshot(port, tmp)
    img = Image.open(tmp).convert("RGB").resize((128, 96))
    px = list(img.get_flattened_data() if hasattr(img, "get_flattened_data") else img.getdata())
    if color == "blue":
        hit = sum(1 for r, g, b in px if b > 120 and r < 60 and g < 60)
    elif color == "gray":  # dialog boxes (TrueNAS installer); a big one = disk list
        hit = sum(1 for r, g, b in px if 150 < r < 190 and abs(r - g) < 8 and abs(r - b) < 8)
    else:
        hit = sum(1 for r, g, b in px if r < 30 and g < 30 and b < 30)
    return hit / len(px)


def wait_screen(port, color, fraction, timeout):
    """Block until at least <fraction> of the screen is <color> (or time out)."""
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            if screen_fraction(port, color) >= fraction:
                return
        except (OSError, ConnectionError):
            pass
        time.sleep(5)
    raise SystemExit(f"timed out after {timeout}s waiting for a {color} screen")


def with_client(fn):
    """Run fn(client) on a fresh VNC connection. A connection kept open while the
    script waits minutes for a screen can be dropped silently by VMware, and keys
    sent on it are lost, so every key/type action connects anew."""
    client = api.connect(f"127.0.0.1::{PORT}", password=None)
    try:
        fn(client)
        time.sleep(0.3)
    finally:
        client.disconnect()


def send_keys(client, keys):
    for k in keys:
        client.keyPress(k)
        time.sleep(0.15)


def do(action, args):
    if action == "shot":
        raw_screenshot(PORT, args[0])
    elif action == "waitscreen":  # waitscreen <blue|gray|black> <fraction> <timeout-s>
        wait_screen(PORT, args[0], float(args[1]), float(args[2]))
    elif action == "keys":
        with_client(lambda c: send_keys(c, args))
    elif action == "type":
        with_client(lambda c: type_text(c, " ".join(args)))
    elif action == "wait":
        time.sleep(float(args[0]))
    else:
        raise SystemExit(f"unknown action {action}")


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    global PORT
    port, action, args = int(sys.argv[1]), sys.argv[2], sys.argv[3:]
    PORT = port
    try:
        if action == "run":
            with open(args[0], encoding="utf-8") as f:
                for line in f:
                    line = line.rstrip(chr(10))
                    if not line.strip() or line.lstrip().startswith("#"):
                        continue
                    verb, _, rest = line.partition(" ")
                    do(verb, [rest] if verb == "type" else rest.split())
        else:
            do(action, args)
    finally:
        api.shutdown()


if __name__ == "__main__":
    main()
