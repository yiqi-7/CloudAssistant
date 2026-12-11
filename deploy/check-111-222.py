import socket, struct, time

HOST = "127.0.0.1"
RESULT = {0: "S_OK", 1: "SERVER_ERROR", 2: "REQUEST_TIMEOUT",
          3: "ALREADY_REDISTERED", 4: "USER_DISAPPEAR",
          5: "ALREADY_LOGIN", 6: "VERFICATE_FAILED"}


def recv_packet(s):
    s.settimeout(6)
    h = b""
    while len(h) < 4:
        d = s.recv(4 - len(h))
        if not d:
            raise ConnectionError("closed")
        h += d
    ln, cmd = struct.unpack("<HH", h)
    rest = b""
    while len(rest) < ln - 4:
        d = s.recv(ln - 4 - len(rest))
        if not d:
            raise ConnectionError("closed")
        rest += d
    return cmd, ln, rest


def try_login(code, acct):
    s = socket.create_connection((HOST, 9868), timeout=8)
    body = (code.encode().ljust(20, b"\x00") + acct.encode().ljust(12, b"\x00")
            + b"pw".ljust(33, b"\x00") + struct.pack("<Q", int(time.time())))
    s.sendall(struct.pack("<HH", 4 + len(body), 2) + body)
    cmd, ln, rest = recv_packet(s)
    rc = struct.unpack("<i", rest[:4])[0]
    s.close()
    return rc


def try_register(code, acct):
    s = socket.create_connection((HOST, 9868), timeout=8)
    body = (code.encode().ljust(20, b"\x00") + (code + "user").encode().ljust(20, b"\x00")
            + acct.encode().ljust(12, b"\x00") + b"pw".ljust(20, b"\x00")
            + struct.pack("<Q", int(time.time())))
    s.sendall(struct.pack("<HH", 4 + len(body), 3) + body)
    cmd, ln, rest = recv_packet(s)
    rc = struct.unpack("<i", rest[:4])[0]
    s.close()
    return rc


print("=" * 55)
for code, acct in [("111", "13800000111"), ("222", "13800000222")]:
    r1 = try_register(code, acct)
    print(f"[register] {code}: {r1} ({RESULT.get(r1,'?')})")
    r2 = try_login(code, acct)
    print(f"[login]    {code}: {r2} ({RESULT.get(r2,'?')})")
print("=" * 55)