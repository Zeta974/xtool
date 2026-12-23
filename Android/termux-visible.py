"""Shows up as "Termux test" in an iPhone's Developer Mode settings (iOS 27).

It only checks that the iPhone can see this phone and connect to it. It doesn't pair.
"""
import array, base64, fcntl, os, select, socket, struct, sys, time, uuid

NAME = "Termux test"
SERVICE = "_remotepairing-pairable-host._tcp.local"
GROUP, PORT = "224.0.0.251", 5353
SECONDS = int(sys.argv[1]) if len(sys.argv) > 1 else 180


def addresses():
    """This phone's addresses on Wi-Fi or its hotspot."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        space = array.array("B", bytes(40 * 64))
        request = struct.pack("iL", len(space), space.buffer_info()[0])
        length = struct.unpack("iL", fcntl.ioctl(s, 0x8912, request))[0]  # SIOCGIFCONF
    found = []
    for i in range(0, length, 40):
        entry = space[i:i + 40].tobytes()
        interface = entry[:16].split(b"\0")[0].decode()
        if not interface.startswith(("lo", "rmnet", "ccmni", "v4-", "dummy", "tun", "p2p")):
            found.append((interface, socket.inet_ntoa(entry[20:24])))
    return found


def name(text):
    return b"".join(bytes([len(p)]) + p.encode() for p in text.split(".")) + b"\0"


def record(owner, kind, data, unique=True, ttl=120):
    return name(owner) + struct.pack(">HHIH", kind, 0x8001 if unique else 1, ttl, len(data)) + data


def announcement(ip, port, identifier, ttl=120):
    instance, host = f"{identifier}.{SERVICE}", f"xtool-{identifier[:8]}.local"
    txt = {"name": NAME, "identifier": identifier, "model": "Mac17,7", "flags": "1", "ver": "26",
           "minVer": "17", "authTag": base64.b64encode(os.urandom(6)).decode()}
    txt = b"".join(bytes([len(t)]) + t for t in (f"{k}={v}".encode() for k, v in txt.items()))
    records = [
        record(SERVICE, 12, name(instance), unique=False, ttl=ttl),
        record(instance, 33, struct.pack(">HHH", 0, 0, port) + name(host), ttl=ttl),
        record(instance, 16, txt, ttl=ttl),
        record(host, 1, socket.inet_aton(ip), ttl=ttl),
    ]
    return struct.pack(">HHHHHH", 0, 0x8400, 0, len(records), 0, 0) + b"".join(records)


def udp(ip):
    """A socket on Bonjour's port: iPhones ignore answers from any other."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        s.bind(("", PORT))
    except OSError as e:
        sys.exit(f"Can't use Bonjour's port, {PORT}: {e}")
    s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton(ip))
    s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 255)
    s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_LOOP, 0)
    try:
        s.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, socket.inet_aton(GROUP) + socket.inet_aton(ip))
    except OSError as e:
        print("can't listen to Bonjour:", e)
    return s


networks = addresses()
print("Networks:", networks or "none. Turn Wi-Fi on.")
if not networks:
    sys.exit(1)
listener = socket.create_server(("", 0))
port, identifier = listener.getsockname()[1], str(uuid.uuid4()).upper()
sockets = {udp(ip): ip for _, ip in networks}
heard, connected, last, end = {}, set(), 0, time.time() + SECONDS
print(f"""
On the iPhone: Settings > Privacy & Security > Developer Mode.
Look for "{NAME}" there, and tap it if you see it. No code will appear: this only tests.
Running for {SECONDS} seconds. Ctrl-C stops it.
""")
try:
    while time.time() < end:
        if time.time() - last >= 1:
            last = time.time()
            for s, ip in sockets.items():
                try:
                    s.sendto(announcement(ip, port, identifier), (GROUP, PORT))
                except OSError as e:
                    print(f"can't send on {ip}: {e}")
        for s in select.select([*sockets, listener], [], [], 0.25)[0]:
            if s is listener:
                peer, address = s.accept()
                peer.settimeout(2)
                try:
                    data = peer.recv(64)
                except OSError:
                    data = b""
                peer.close()
                if address[0] not in connected:
                    print(f"CONNECTED: {address[0]}, first bytes {data[:12]!r}")
                connected.add(address[0])
                continue
            data, address = s.recvfrom(9000)
            if address[0] in sockets.values():
                continue
            asks = len(data) > 2 and not data[2] & 0x80 and b"_remotepairing-pairable-host" in data
            count = heard.setdefault(address[0], [0, 0])
            count[0] += 1
            count[1] += asks
            if asks:
                if count[1] == 1:
                    print(f"ASKED: {address[0]} is looking for computers to pair with")
                try:
                    s.sendto(announcement(sockets[s], port, identifier), (GROUP, PORT))
                except OSError:
                    pass
except KeyboardInterrupt:
    pass
for s, ip in sockets.items():
    try:
        s.sendto(announcement(ip, port, identifier, ttl=0), (GROUP, PORT))
    except OSError:
        pass
print("\nResult")
print("  Bonjour messages received (total, asking for us):", heard or "none")
print("  Connected to us:", sorted(connected) or "nobody")
