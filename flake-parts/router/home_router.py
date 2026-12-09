"""Sync the home router with the NixOS configs.

The flake collects every NixOS host's homeRouter settings into a JSON file:
port forwards, and static DHCP reservations that pin a host's LAN address.
This tool logs in to the Zyxel router through the encrypted JSON API its web
UI uses, compares the router's tables with that file, and with `apply` adds,
changes and deletes entries until they match.
"""

import argparse
import base64
import html
import http.cookiejar
import ipaddress
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from typing import Callable

from Crypto.Cipher import AES, PKCS1_v1_5
from Crypto.PublicKey import RSA
from Crypto.Util.Padding import pad, unpad

PROTOCOLS = {"tcp": "TCP", "udp": "UDP", "both": "ALL"}
# TR-069 connection-request ports: the router keeps them for the provider.
RESERVED_PORTS = (7547, 7548)
MAC_RE = re.compile(r"[0-9a-f]{2}(:[0-9a-f]{2}){5}")
# Fields this tool owns in each table; any difference becomes an update.
FORWARD_FIELDS = (
    "Enable",
    "Protocol",
    "Description",
    "Interface",
    "ExternalPortStart",
    "ExternalPortEnd",
    "InternalPortStart",
    "InternalPortEnd",
    "InternalClient",
    "SetRemoteIP",
)
RESERVATION_FIELDS = ("Enable", "BrWan", "MACAddr", "IPAddr")
CHANGES = ("delete", "update", "create")
MAX_STEPS = 100


class RouterError(Exception):
    pass


def b64(data):
    return base64.b64encode(data).decode()


class Router:
    """A logged-in session with the router, mirroring the web UI's requests."""

    def __init__(self, url, user):
        self.url = url.rstrip("/")
        self.user = user
        jar = http.cookiejar.CookieJar()
        self.opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))
        self.aes_key = None
        self.session = None

    def _cipher(self, iv):
        return AES.new(base64.b64decode(self.aes_key), AES.MODE_CBC, base64.b64decode(iv)[:16])

    def _encrypt(self, obj):
        iv = b64(os.urandom(32))
        content = self._cipher(iv).encrypt(pad(json.dumps(obj).encode(), 16))
        return {"content": b64(content), "key": "", "iv": iv}

    def _decrypt(self, resp):
        raw = self._cipher(resp["iv"]).decrypt(base64.b64decode(resp["content"]))
        return json.loads(unpad(raw, 16).decode())

    def _request(self, method, path, body=None, csrf=False):
        data = None if body is None else json.dumps(body).encode()
        req = urllib.request.Request(self.url + path, data=data, method=method)
        req.add_header("If-Modified-Since", "Thu, 01 Jun 1970 00:00:00 GMT")
        if data is not None:
            req.add_header("Content-Type", "application/json")
        if csrf:
            req.add_header("CSRFToken", self.session)
        try:
            with self.opener.open(req, timeout=30) as r:
                status, text = r.status, r.read().decode()
        except urllib.error.HTTPError as e:
            status, text = e.code, e.read().decode()
        except urllib.error.URLError as e:
            raise RouterError(f"{method} {path}: {e.reason}") from e
        try:
            resp = json.loads(text)
        except ValueError:
            raise RouterError(f"{method} {path}: HTTP {status}, not JSON: {text[:200]!r}") from None
        if isinstance(resp, dict) and "iv" in resp and "content" in resp and self.aes_key:
            resp = self._decrypt(resp)
        # The router rotates the CSRF token: a write's reply carries the next one.
        if isinstance(resp, dict) and resp.get("sessionkey"):
            self.session = resp["sessionkey"]
        return status, resp

    def login(self, password):
        _, pub = self._request("GET", "/getRSAPublickKey")
        rsa = RSA.import_key(pub["RSAPublicKey"])
        self.aes_key = b64(os.urandom(32))
        body = self._encrypt({
            "Input_Account": self.user,
            "Input_Passwd": b64(password.encode()),
            "currLang": "en",
            "RememberPassword": 0,
            "SHA512_password": False,
        })
        body["key"] = b64(PKCS1_v1_5.new(rsa).encrypt(self.aes_key.encode()))
        status, resp = self._request("POST", "/UserLogin", body)
        if status != 200 or not resp.get("sessionkey"):
            raise RouterError(f"login failed: HTTP {status}: {resp.get('result', resp)}")
        self.session = resp["sessionkey"]

    def logout(self):
        if self.session:
            try:
                self._request("POST", "/cgi-bin/UserLogout", csrf=True)
            except RouterError:
                pass
            self.session = None

    def dal(self, method, oid, obj=None, **query):
        path = "/cgi-bin/DAL?" + urllib.parse.urlencode({"oid": oid, **query})
        body = None if obj is None else self._encrypt(obj)
        status, resp = self._request(method, path, body, csrf=method != "GET")
        if status != 200 or not isinstance(resp, dict) or resp.get("result") != "ZCFG_SUCCESS":
            result = resp.get("result") if isinstance(resp, dict) else resp
            detail = resp.get("ReplyMsg", "") if isinstance(resp, dict) else ""
            raise RouterError(f"{method} oid={oid}: HTTP {status}: {result} {detail}".strip())
        return resp

    def table(self, oid):
        rows = self.dal("GET", oid).get("Object") or []
        # The router HTML-escapes strings, as the web UI undoes on every GET.
        rows = [{k: html.unescape(v) if isinstance(v, str) else v for k, v in row.items()} for row in rows]
        for row in rows:
            if isinstance(row.get("MACAddr"), str):
                row["MACAddr"] = row["MACAddr"].lower()
        return rows

    def lan(self):
        """The router's own address on the home LAN, with its subnet."""
        lan = self.table("lan")[0]
        return ipaddress.IPv4Interface(f"{lan['IPAddress']}/{lan['SubnetMask']}")


def bws_secret(secret_id):
    try:
        r = subprocess.run(
            ["bws", "secret", "get", secret_id, "--output", "json", "--color", "no"],
            capture_output=True,
            text=True,
            check=False,
        )
    except FileNotFoundError:
        raise RouterError("bws is not on PATH") from None
    if r.returncode != 0:
        raise RouterError(f"bws secret get {secret_id} failed: {r.stderr.strip()}")
    return json.loads(r.stdout)["value"]


# --- Port forwards -----------------------------------------------------------

def overlaps(a, b):
    same_protocol = a["Protocol"] == b["Protocol"] or "ALL" in (a["Protocol"], b["Protocol"])
    return same_protocol and a["ExternalPortStart"] <= b["ExternalPortEnd"] and b["ExternalPortStart"] <= a["ExternalPortEnd"]


def same_range(a, b):
    return (a["ExternalPortStart"], a["ExternalPortEnd"]) == (b["ExternalPortStart"], b["ExternalPortEnd"])


def desired_forwards(forwards):
    """Turn the flake's forwards into router rules; return (rules, errors)."""
    rules, errors = [], []
    for fw in forwards:
        rid = f"{fw['host']}.{fw['name']}"
        start, end, internal = fw["externalPort"], fw["externalPortEnd"], fw["internalPort"]
        span = end - start
        if fw["protocol"] not in PROTOCOLS:
            errors.append(f"{rid}: unknown protocol {fw['protocol']!r}")
        if not 1 <= start <= end <= 65535:
            errors.append(f"{rid}: bad external port range {start}-{end}")
        elif not 1 <= internal <= 65535 - span:
            errors.append(f"{rid}: internal ports {internal}-{internal + span} are out of range")
        if any(start <= p <= end for p in RESERVED_PORTS):
            errors.append(f"{rid}: ports {RESERVED_PORTS[0]}-{RESERVED_PORTS[-1]} are reserved by the router")
        if len(fw["description"]) > 256:
            errors.append(f"{rid}: description is longer than 256 characters")
        try:
            ipaddress.IPv4Address(fw["internalClient"] or "")
        except ValueError:
            errors.append(f"{rid}: {fw['internalClient']!r} is not an IPv4 address (set homeRouter.lanAddress on {fw['host']})")
        rules.append((rid, {
            "Enable": True,
            "Protocol": PROTOCOLS.get(fw["protocol"], fw["protocol"]),
            "Description": fw["description"],
            "Interface": "",
            "ExternalPortStart": start,
            "ExternalPortEnd": end,
            "InternalPortStart": internal,
            "InternalPortEnd": internal + span,
            "InternalClient": fw["internalClient"],
            "SetRemoteIP": False,
            "RemoteHost": "",
            "X_ZYXEL_AutoDetectWanStatus": True,
        }))
    for i, (a_id, a) in enumerate(rules):
        for b_id, b in rules[i + 1:]:
            if overlaps(a, b):
                errors.append(f"{a_id} and {b_id} forward the same external port")
    return rules, errors


def port_range(start, end):
    return str(start) if start == end else f"{start}-{end}"


def describe_forward(rule):
    protocol = "TCP/UDP" if rule["Protocol"] == "ALL" else rule["Protocol"]
    ports = port_range(rule["ExternalPortStart"], rule["ExternalPortEnd"])
    target = f"{rule['InternalClient']}:{port_range(rule['InternalPortStart'], rule['InternalPortEnd'])}"
    disabled = "" if rule.get("Enable", True) else " (disabled)"
    return f"{protocol} {ports} -> {target} \"{rule['Description']}\"{disabled}"


# --- Static DHCP reservations ------------------------------------------------

def desired_reservations(reservations):
    """Turn the flake's reservations into router entries; return (entries, errors)."""
    entries, errors = [], []
    for r in reservations:
        rid = r["host"]
        mac = r["macAddress"].lower()
        if not MAC_RE.fullmatch(mac) or int(mac[:2], 16) & 1 or mac == "00:00:00:00:00:00":
            errors.append(f"{rid}: {r['macAddress']!r} is not a unicast MAC address")
        try:
            ipaddress.IPv4Address(r["ipAddress"] or "")
        except ValueError:
            errors.append(f"{rid}: {r['ipAddress']!r} is not an IPv4 address")
        # BrWan is the LAN group; "Default" is the home LAN.
        entries.append((rid, {"Enable": True, "BrWan": "Default", "MACAddr": mac, "IPAddr": r["ipAddress"]}))
    for i, (a_id, a) in enumerate(entries):
        for b_id, b in entries[i + 1:]:
            if a["MACAddr"] == b["MACAddr"]:
                errors.append(f"{a_id} and {b_id} have the same MAC address")
            if a["IPAddr"] == b["IPAddr"]:
                errors.append(f"{a_id} and {b_id} reserve the same IP address")
    return entries, errors


def reservation_clash(entry, want):
    return entry["MACAddr"] == want["MACAddr"] or entry["IPAddr"] == want["IPAddr"]


def describe_reservation(entry):
    disabled = "" if entry.get("Enable", True) else " (disabled)"
    return f"{entry['MACAddr']} -> {entry['IPAddr']}{disabled}"


# --- Planning and applying ---------------------------------------------------

@dataclass
class Table:
    """One router table whose entries the config declares."""

    oid: str
    title: str
    desired: list
    fields: tuple
    # Tried in order to pair a router entry with a declared one.
    matchers: tuple
    clashes: Callable
    describe: Callable
    # The field holding the LAN address the entry points at.
    address_field: str
    # Delete router entries that no host declares.
    prune: bool


def make_plan(current, t):
    """Return the actions that make `current` match `t.desired`, in run order.

    Each router entry is paired with a declared one by the first matcher that
    fits. Unpaired router entries are deleted when they clash with a declared
    entry, or when the table prunes; otherwise they are kept.
    """
    free = list(current)
    matched = {}
    for match in t.matchers:
        for rid, want in t.desired:
            if rid in matched:
                continue
            for rule in free:
                if match(rule, want):
                    matched[rid] = rule
                    free.remove(rule)
                    break

    deletes, keeps = [], []
    for rule in free:
        clash = any(t.clashes(rule, want) for _, want in t.desired)
        if clash or t.prune:
            reason = "clashes with the config" if clash else "not in the config"
            deletes.append({"kind": "delete", "rule": rule, "reason": reason})
        else:
            keeps.append({"kind": "keep", "rule": rule, "reason": "not in the config, kept"})
    deletes.sort(key=lambda a: -a["rule"]["Index"])

    updates, creates, same = [], [], []
    for rid, want in t.desired:
        rule = matched.get(rid)
        if rule is None:
            creates.append({"kind": "create", "rid": rid, "want": want})
            continue
        diff = [(k, rule.get(k), want[k]) for k in t.fields if rule.get(k) != want[k]]
        action = {"kind": "update" if diff else "same", "rid": rid, "rule": rule, "want": want, "diff": diff}
        (updates if diff else same).append(action)
    return deletes + updates + creates + keeps + same


def lan_errors(lan, tables):
    """Check that every declared address is a host address on the router's LAN."""
    errors = []
    taken = {lan.ip, lan.network.network_address, lan.network.broadcast_address}
    for t in tables:
        for rid, want in t.desired:
            addr = ipaddress.IPv4Address(want[t.address_field])
            if addr not in lan.network or addr in taken:
                errors.append(f"{rid}: {addr} is not a free host address on the router's LAN {lan.network}")
    return errors


def print_plan(t, current, actions):
    print(f"{t.title}: {len(current)} on the router, {len(t.desired)} in the config.")
    for a in actions:
        kind = a["kind"]
        if kind == "delete":
            print(f"  - #{a['rule']['Index']} {t.describe(a['rule'])}: {a['reason']}")
        elif kind == "keep":
            print(f"  ! #{a['rule']['Index']} {t.describe(a['rule'])}: {a['reason']}")
        elif kind == "create":
            print(f"  + {a['rid']}: {t.describe(a['want'])}")
        elif kind == "update":
            print(f"  ~ {a['rid']}: #{a['rule']['Index']} {t.describe(a['rule'])}")
            for field, old, new in a["diff"]:
                print(f"        {field}: {old!r} -> {new!r}")
        else:
            print(f"  = {a['rid']}: #{a['rule']['Index']} {t.describe(a['rule'])}")


def action_key(a):
    if a["kind"] == "delete":
        rule = {k: v for k, v in a["rule"].items() if k != "Index"}
        return ("delete", json.dumps(rule, sort_keys=True))
    return (a["kind"], a["rid"])


def apply(router, tables):
    """Run one action at a time, re-reading the tables after each change."""
    done = set()
    for _ in range(MAX_STEPS):
        pending = [(t, a) for t in tables for a in make_plan(router.table(t.oid), t) if a["kind"] in CHANGES]
        if not pending:
            return
        t, a = pending[0]
        key = (t.oid, *action_key(a))
        if key in done:
            raise RouterError(f"the router accepted '{a['kind']} {a.get('rid', '')}' in {t.title} but did not change; stopping")
        done.add(key)
        if a["kind"] == "delete":
            print(f"{t.title}: deleting #{a['rule']['Index']} {t.describe(a['rule'])}")
            router.dal("DELETE", t.oid, Index=a["rule"]["Index"])
        elif a["kind"] == "update":
            print(f"{t.title}: changing {a['rid']}: {t.describe(a['want'])}")
            router.dal("PUT", t.oid, {**a["want"], "Index": a["rule"]["Index"]})
        else:
            print(f"{t.title}: adding {a['rid']}: {t.describe(a['want'])}")
            router.dal("POST", t.oid, a["want"])
    raise RouterError(f"still not in sync after {MAX_STEPS} changes; stopping")


def build_tables(config, prune):
    """Return (tables, errors) for the flake's config."""
    reservations, res_errors = desired_reservations(config["reservations"])
    forwards, fw_errors = desired_forwards(config["forwards"])
    tables = [
        Table(
            oid="static_dhcp",
            title="Static DHCP",
            desired=reservations,
            fields=RESERVATION_FIELDS,
            matchers=(lambda rule, want: rule["MACAddr"] == want["MACAddr"],),
            clashes=reservation_clash,
            describe=describe_reservation,
            address_field="IPAddr",
            # Other devices may have reservations made in the web UI.
            prune=False,
        ),
        Table(
            oid="nat",
            title="Port forwards",
            desired=forwards,
            fields=FORWARD_FIELDS,
            matchers=(lambda rule, want: same_range(rule, want) and rule["Protocol"] == want["Protocol"], same_range),
            clashes=overlaps,
            describe=describe_forward,
            address_field="InternalClient",
            prune=prune,
        ),
    ]
    return tables, res_errors + fw_errors


def main():
    parser = argparse.ArgumentParser(
        prog="home-router",
        description="Compare the router's port forwards and static DHCP reservations with the NixOS configs (plan), or make them match (apply).",
    )
    parser.add_argument("command", nargs="?", choices=["plan", "apply", "validate"], default="plan")
    parser.add_argument(
        "--config",
        default=os.environ.get("HOME_ROUTER_CONFIG"),
        help="JSON file built by the flake (default: $HOME_ROUTER_CONFIG)",
    )
    parser.add_argument(
        "--keep-unmanaged",
        action="store_true",
        help="keep port forwards that no host declares instead of deleting them",
    )
    args = parser.parse_args()
    if not args.config:
        parser.error("no --config given and HOME_ROUTER_CONFIG is not set")
    with open(args.config) as f:
        config = json.load(f)

    tables, errors = build_tables(config, prune=not args.keep_unmanaged)
    if errors:
        print("Config errors:", *errors, sep="\n  ", file=sys.stderr)
        return 1
    if args.command == "validate":
        print(", ".join(f"{len(t.desired)} {t.title.lower()}" for t in tables) + "; no conflicts.")
        return 0

    settings = config["router"]
    router = Router(settings["url"], settings["user"])
    try:
        router.login(bws_secret(settings["passwordBwsSecretId"]))
        errors = lan_errors(router.lan(), tables)
        if errors:
            print("Config errors:", *errors, sep="\n  ", file=sys.stderr)
            return 1
        print(f"Router {settings['url']}:")
        counts = dict.fromkeys(CHANGES, 0)
        for t in tables:
            current = router.table(t.oid)
            actions = make_plan(current, t)
            print_plan(t, current, actions)
            for a in actions:
                if a["kind"] in counts:
                    counts[a["kind"]] += 1
        print(f"Plan: {counts['create']} to add, {counts['update']} to change, {counts['delete']} to delete.")
        changes = sum(counts.values())
        if args.command == "apply" and changes:
            apply(router, tables)
            print("Router now matches the config.")
        elif args.command == "plan" and changes:
            print("Run with `apply` to make these changes.")
    except RouterError as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    finally:
        router.logout()
    return 0


if __name__ == "__main__":
    sys.exit(main())
