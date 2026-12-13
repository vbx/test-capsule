"""Generate or check the local MetalLB configuration before Kind starts."""
import json
import os
import re
import subprocess
import tempfile
from ipaddress import IPv4Address, IPv4Network
from pathlib import Path

CONFIG = Path(".lab/config.env")
IP_KEYS = ("METALLB_SUBNET", "TENANT_A_IP", "TENANT_B_IP")
INTERFACES = {"KIND_INTERFACE": "eth0", "METALLB_INTERFACE": "vip0"}


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def select_subnet(occupied):
    for block in ("172.30.0.0/16", "192.168.0.0/16", "10.250.0.0/16"):
        candidates = IPv4Network(block)
        if any(candidates.subnet_of(net) for net in occupied):
            continue
        for subnet in candidates.subnets(new_prefix=29):
            if not any(subnet.overlaps(net) for net in occupied):
                return subnet
    raise ValueError("Aucune plage libre détectée. Spécifier un sous-réseau dans .lab/config.env.")


def configure():
    cluster = os.environ["LAB_CLUSTER"]
    ids = output("docker", "network", "ls", "-q").split()
    networks = json.loads(output("docker", "network", "inspect", *ids)) if ids else []
    occupied = []
    existing = None
    own_bridge = None
    for network in networks:
        for pool in network["IPAM"].get("Config") or []:
            cidr = pool.get("Subnet", "")
            if not cidr or ":" in cidr:
                continue
            subnet = IPv4Network(cidr)
            if network["Name"] != cluster + "-metallb":
                occupied.append(subnet)
                continue
            if (not network["Internal"] or network["Driver"] != "bridge"
                    or (network["Labels"] or {}).get("capsule-lab") != cluster):
                raise ValueError("Le réseau Docker existant ne correspond pas au lab.")
            aux = pool.get("AuxiliaryAddresses") or pool.get("AuxAddress") or {}
            existing = (str(subnet), aux["tenant-a"], aux["tenant-b"])
            own_bridge = (network["Options"] or {}).get("com.docker.network.bridge.name") or "br-" + network["Id"][:12]

    for route in json.loads(output("ip", "-j", "-4", "route", "show", "table", "all")):
        dst = route.get("dst", "default")
        if dst not in ("default", "0.0.0.0/0") and route.get("dev") != own_bridge:
            occupied.append(IPv4Network(dst, strict=False))

    values = {}
    original = CONFIG.read_text() if CONFIG.exists() else None
    if original is not None:
        for line in original.splitlines():
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            key, sep, value = line.partition("=")
            if not sep or (key not in IP_KEYS and key not in INTERFACES) or key in values:
                raise ValueError(f"Ligne invalide dans {CONFIG} : {line}")
            values[key] = value
        chosen = tuple(values[key] for key in IP_KEYS)
    elif existing:
        chosen = existing
    else:
        subnet = select_subnet(occupied)
        chosen = (str(subnet), str(subnet[5]), str(subnet[6]))

    subnet = IPv4Network(chosen[0])
    ips = [IPv4Address(value) for value in chosen[1:]]
    if any(subnet.overlaps(net) for net in occupied):
        raise ValueError(f"{subnet} chevauche une route ou un réseau Docker.")
    if subnet.prefixlen > 29 or ips[0] == ips[1] or any(
        ip not in subnet or ip in (subnet[0], subnet[1], subnet.broadcast_address) for ip in ips
    ):
        raise ValueError("Choisir deux IP distinctes et utilisables du sous-réseau, hors passerelle.")
    if existing and existing != chosen:
        raise ValueError("La configuration diffère du bridge en service. Restaurer les valeurs ou recréer le lab.")
    interfaces = {key: values.get(key, default) for key, default in INTERFACES.items()}
    for key, name in interfaces.items():
        if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.-]{0,14}", name) or name == "lo":
            raise ValueError(f"{key} doit désigner une interface valide (1 à 15 caractères, hors lo).")
    if len(set(interfaces.values())) != len(interfaces):
        raise ValueError("Les interfaces Kind et MetalLB doivent être distinctes.")

    if original is None or any(key not in values for key in INTERFACES):
        CONFIG.parent.mkdir(exist_ok=True)
        with tempfile.NamedTemporaryFile(mode="w", dir=CONFIG.parent, delete=False) as tmp:
            if original is None:
                tmp.writelines(f"{key}={value}\n" for key, value in zip(IP_KEYS, chosen))
            else:
                tmp.write(original.rstrip("\n") + "\n")
            for key, name in interfaces.items():
                if key not in values:
                    tmp.write(f"{key}={name}\n")
        try:
            if original is None:
                os.link(tmp.name, CONFIG)
            else:
                os.replace(tmp.name, CONFIG)
        finally:
            Path(tmp.name).unlink(missing_ok=True)
    print(f"{CONFIG} : {subnet}, tenant A {ips[0]}, tenant B {ips[1]}")


if __name__ == "__main__":
    try:
        configure()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"Configuration du lab impossible : {error}")
