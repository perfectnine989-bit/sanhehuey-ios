"""Check offline routing and the personal target, without a real profile."""
from pathlib import Path
from ipaddress import ip_address, ip_network, collapse_addresses

root = Path(__file__).resolve().parent
nets = [ip_network(line) for line in (root / "Routes/ru.txt").read_text().splitlines()]
assert all(n.is_global and n.prefixlen >= (8 if n.version == 4 else 20) for n in nets)
for family in (4, 6):
    ranges = [n for n in nets if n.version == family]
    assert len(ranges) > 1000 and len(ranges) == len(list(collapse_addresses(ranges)))
    print("IPv%d: %d" % (family, len(ranges)))

def direct(addr):
    return any(ip_address(addr) in net for net in nets)

for addr in ("77.88.55.55", "87.240.132.72", "213.180.193.3", "2a02:6b8::1"):
    assert direct(addr), addr
for addr in ("1.1.1.1", "8.8.8.8", "2606:4700:4700::1111", "31.59.74.116"):
    assert not direct(addr), addr

spec = (root.parent / "boss.yml").read_text()
assert "WireGuardKit" in spec and "Personal/Routes/ru.txt" in spec
assert "Libbox" not in spec and "ByeDPI" not in spec
for path in list(root.glob("*/*.swift")) + [root.parent / "App" / name for name in
        ("Theme.swift", "Glass.swift", "SceneBackground.swift")]:
    code = path.read_text()
    for token in ("URLSession", "SiteSession", "SiteRoutes", "Credentials.", "CDN_LINK", "PrivateKey ="):
        assert token not in code, (path, token)
print("Offline target and sample routes OK")
