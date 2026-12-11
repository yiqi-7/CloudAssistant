import socket, struct, time, sys

HOST = "127.0.0.1"
PORT = 9868

def reg(code, count):
    s = socket.create_connection((HOST, PORT), timeout=8)
    body = (code.encode().ljust(20, b"\0") + b"nm".ljust(20, b"\0")
            + count.encode().ljust(12, b"\0") + b"pw".ljust(20, b"\0")
            + struct.pack("<Q", int(time.time())))
    pkt = struct.pack("<HH", 4 + len(body), 3) + body
    print(f"  Register code={code} len={len(pkt)}")
    s.sendall(pkt)
    try:
        d = s.recv(64)
        if not d:
            print("  -> CONNECTION CLOSED by server (no reply)")
        else:
            ln, cmd = struct.unpack("<HH", d[:4])
            rc = struct.unpack("<i", d[4:8])[0] if len(d) >= 8 else -1
            print(f"  -> cmd={cmd} len={ln} rc={rc}")
    except socket.timeout:
        print("  -> TIMEOUT (no reply)")
    s.close()

if __name__ == "__main__":
    # 每次用新的 code，避免 ALREADY_REDISTERED 干扰
    for i, c in enumerate(["NEWA1", "NEWA2"]):
        print(f"--- attempt {i+1} ---")
        reg(c, f"1390000000{i}")
        time.sleep(0.5)