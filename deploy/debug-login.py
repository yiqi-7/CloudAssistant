import socket, struct, time, sys

HOST = "127.0.0.1"
PORT = 9868

def try_register(code=b"TEST02"):
    s = socket.create_connection((HOST, PORT), timeout=6)
    print("  connected to login server")
    body = (code.ljust(20, b"\0") + b"n2".ljust(20, b"\0")
            + b"13800000001".ljust(12, b"\0") + b"pw".ljust(20, b"\0")
            + struct.pack("<Q", int(time.time())))
    pkt = struct.pack("<HH", 4 + len(body), 3) + body
    print("  sending Register len =", len(pkt), "(期望 88)")
    s.sendall(pkt)
    try:
        d = s.recv(64)
        print("  raw resp:", d.hex() if d else "(closed)")
        if len(d) >= 8:
            ln, cmd = struct.unpack("<HH", d[:4])
            rc = struct.unpack("<i", d[4:8])[0]
            print(f"  cmd={cmd} len={ln} result={rc}")
    except socket.timeout:
        print("  recv TIMEOUT")
    finally:
        s.close()

def try_login(code=b"TEST02"):
    s = socket.create_connection((HOST, PORT), timeout=6)
    # UserLogin: head(4) + code[20] + count[12] + passwd[33] + u64  = 4+20+12+33+8 = 77
    body = (code.ljust(20, b"\0") + b"13800000001".ljust(12, b"\0")
            + b"pw".ljust(33, b"\0") + struct.pack("<Q", int(time.time())))
    pkt = struct.pack("<HH", 4 + len(body), 2) + body
    print("  sending Login len =", len(pkt), "(期望 81)")
    s.sendall(pkt)
    try:
        d = s.recv(64)
        print("  raw resp:", d.hex() if d else "(closed)")
        if len(d) >= 8:
            ln, cmd = struct.unpack("<HH", d[:4])
            rc = struct.unpack("<i", d[4:8])[0]
            port = struct.unpack("<H", d[8:10])[0] if len(d) >= 10 else 0
            ip = d[10:26].split(b"\0")[0].decode("utf-8", "replace")
            print(f"  cmd={cmd} len={ln} result={rc} sigSvr={ip}:{port}")
    except socket.timeout:
        print("  recv TIMEOUT")
    finally:
        s.close()

if __name__ == "__main__":
    print("=== Register ===")
    try_register()
    print("=== Login ===")
    try_login()