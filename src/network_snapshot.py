"""Read-only, best-effort local network configuration snapshot.

This module does not send network traffic.  It reads operating-system
configuration through standard utilities/files and redacts addresses unless
the caller explicitly opts in to revealing them.
"""

from __future__ import annotations

import argparse
import json
import math
import platform
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable, Sequence

DEFAULT_TIMEOUT_SECONDS = 3.0
Runner = Callable[..., subprocess.CompletedProcess[str]]
FileReader = Callable[[str], str]


def _run(args: Sequence[str], timeout: float = DEFAULT_TIMEOUT_SECONDS) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        list(args), capture_output=True, text=True, timeout=timeout, check=False,
    )


def _read_text(path: str) -> str:
    return Path(path).read_text(encoding="utf-8", errors="replace")


def _command(runner: Runner, args: Sequence[str], timeout: float) -> tuple[str | None, str | None]:
    """Return stdout or a short failure reason; never include command output in errors."""
    try:
        result = runner(args, timeout=timeout)
    except subprocess.TimeoutExpired:
        return None, "timeout"
    except (OSError, subprocess.SubprocessError) as exc:
        # Keep host paths and exception details out of exported diagnostics.
        return None, "unavailable: " + type(exc).__name__
    if result.returncode != 0:
        return None, "command_failed"
    return result.stdout or "", None


def _section(value: Any = None, error: str | None = None, status: str | None = None) -> dict[str, Any]:
    result = {"status": status or ("ok" if error is None else "unavailable")}
    if error is None or status == "partial":
        result["data"] = value
    if error is not None:
        result["reason"] = error
    return result


def _json_command(runner: Runner, args: Sequence[str], timeout: float) -> tuple[Any | None, str | None]:
    output, error = _command(runner, args, timeout)
    if error:
        return None, error
    try:
        return json.loads(output or ""), None
    except (ValueError, TypeError):
        return None, "invalid_output"


def _address(value: str | None, reveal: bool) -> str:
    if value in ("default", "*"):
        return str(value)
    return value if reveal else "[redacted]"


def _linux_interfaces(runner: Runner, timeout: float, reveal: bool) -> dict[str, Any]:
    rows, error = _json_command(runner, ["ip", "-j", "address", "show"], timeout)
    if error:
        return _section(error=error)
    if not isinstance(rows, list):
        return _section(error="invalid_output")
    result = []
    for row in rows:
        if not isinstance(row, dict) or not isinstance(row.get("addr_info", []), list):
            return _section(error="invalid_output")
        if not isinstance(row.get("flags", []), list):
            return _section(error="invalid_output")
        addresses = []
        for info in row.get("addr_info", []):
            if isinstance(info, dict):
                addresses.append({"family": info.get("family"), "address": _address(str(info.get("local", "")), reveal), "prefix_length": info.get("prefixlen")})
        result.append({"name": row.get("ifname"), "up": "UP" in row.get("flags", []), "mtu": row.get("mtu"), "addresses": addresses})
    return _section(result)


def _linux_routes(runner: Runner, timeout: float, reveal: bool) -> dict[str, Any]:
    all_rows: list[dict[str, Any]] = []
    errors = []
    successful_families = 0
    for family in (4, 6):
        args = ["ip", "-j", f"-{family}", "route", "show", "table", "all"]
        rows, error = _json_command(runner, args, timeout)
        if error:
            errors.append(error)
        elif not isinstance(rows, list) or any(not isinstance(row, dict) for row in rows):
            errors.append("invalid_output")
        else:
            successful_families += 1
            for row in rows:
                # Allowlist only known non-sensitive route metadata; never copy
                # arbitrary values (iproute2 can nest sensitive multipath data).
                item = {key: row[key] for key in ("dev", "protocol", "scope", "table", "metric", "type", "flags", "tos", "onlink", "expires", "mtu", "advmss", "pref", "nhid") if key in row}
                for key in ("dst", "gateway", "prefsrc", "src"):
                    if key in row:
                        item[key] = _address(str(row[key]), reveal)
                nexthops = row.get("nexthops")
                if isinstance(nexthops, list):
                    safe_hops = []
                    for hop in nexthops:
                        if not isinstance(hop, dict):
                            errors.append("invalid_output")
                            continue
                        safe_hop = {key: hop[key] for key in ("dev", "weight", "flags", "id") if key in hop}
                        if "gateway" in hop:
                            safe_hop["gateway"] = _address(str(hop["gateway"]), reveal)
                        safe_hops.append(safe_hop)
                    item["nexthops"] = safe_hops
                elif nexthops is not None:
                    errors.append("invalid_output")
                item["family"] = family
                all_rows.append(item)
    if successful_families == 0:
        return _section(error=errors[0] if errors else "invalid_output")
    return _section(all_rows, errors[0] if errors else None, "partial" if errors else None)


def _linux_neighbors(runner: Runner, timeout: float, reveal: bool) -> dict[str, Any]:
    all_rows: list[dict[str, Any]] = []
    errors = []
    successful_families = 0
    for family in (4, 6):
        args = ["ip", "-j", f"-{family}", "neigh", "show"]
        rows, error = _json_command(runner, args, timeout)
        if error:
            errors.append(error)
        elif not isinstance(rows, list) or any(not isinstance(row, dict) for row in rows):
            errors.append("invalid_output")
        else:
            successful_families += 1
            for row in rows:
                item = {key: row[key] for key in ("dev", "state", "flags", "router", "proxy") if key in row}
                for key in ("dst", "lladdr"):
                    if key in row:
                        item[key] = _address(str(row[key]), reveal)
                item["family"] = family
                all_rows.append(item)
    if successful_families == 0:
        return _section(error=errors[0] if errors else "invalid_output")
    return _section(all_rows, errors[0] if errors else None, "partial" if errors else None)


def _linux_rules(runner: Runner, timeout: float, reveal: bool) -> dict[str, Any]:
    all_rows: list[dict[str, Any]] = []
    errors = []
    successful_families = 0
    safe_fields = ("priority", "fwmark", "fwmask", "iif", "oif", "table", "action", "goto", "suppress_prefixlength", "suppress_ifgroup", "not", "uidrange", "ipproto", "sport", "dport", "l3mdev")
    for family in (4, 6):
        args = ["ip", "-j", f"-{family}", "rule", "show"]
        rows, error = _json_command(runner, args, timeout)
        if error:
            errors.append(error)
        elif not isinstance(rows, list) or any(not isinstance(row, dict) for row in rows):
            errors.append("invalid_output")
        else:
            successful_families += 1
            for row in rows:
                item = {key: row[key] for key in safe_fields if key in row}
                for key in ("src", "dst"):
                    if key in row:
                        item[key] = _address(str(row[key]), reveal)
                item["family"] = family
                all_rows.append(item)
    if successful_families == 0:
        return _section(error=errors[0] if errors else "invalid_output")
    return _section(all_rows, errors[0] if errors else None, "partial" if errors else None)


def _linux_forwarding(reader: FileReader) -> dict[str, Any]:
    values = {}
    for label, path in (("ipv4", "/proc/sys/net/ipv4/ip_forward"), ("ipv6", "/proc/sys/net/ipv6/conf/all/forwarding")):
        try:
            raw = reader(path).strip()
        except OSError:
            continue
        if raw in ("0", "1"):
            values[label] = raw == "1"
    if len(values) == 2:
        return _section(values)
    if values:
        return _section(values, "partial_configuration", "partial")
    return _section(error="unavailable")


def _resolv_conf(reader: FileReader, reveal: bool) -> dict[str, Any]:
    try:
        content = reader("/etc/resolv.conf")
    except OSError:
        return _section(error="unavailable")
    nameservers = []
    for line in content.splitlines():
        match = re.match(r"\s*nameserver\s+(\S+)", line)
        if match:
            nameservers.append(_address(match.group(1), reveal))
    return _section({"nameserver_count": len(nameservers), "nameservers": nameservers})


def _parse_ifconfig(text: str, reveal: bool) -> list[dict[str, Any]]:
    result: list[dict[str, Any]] = []
    current: dict[str, Any] | None = None
    for line in text.splitlines():
        head = re.match(r"^([^\s:]+):\s+flags=.*?<([^>]*)>", line)
        if head:
            current = {"name": head.group(1), "up": "UP" in head.group(2).split(","), "addresses": []}
            result.append(current)
        elif current is not None:
            ipv4 = re.search(r"\binet\s+(\d+(?:\.\d+){3})", line)
            ipv6 = re.search(r"\binet6\s+([0-9a-fA-F:]+)", line)
            if ipv4:
                current["addresses"].append({"family": "inet", "address": _address(ipv4.group(1), reveal)})
            elif ipv6:
                current["addresses"].append({"family": "inet6", "address": _address(ipv6.group(1), reveal)})
    return result


def _parse_netstat(text: str, reveal: bool) -> list[dict[str, Any]]:
    rows = []
    for line in text.splitlines():
        fields = line.split()
        if len(fields) >= 3 and (fields[0] == "default" or "." in fields[0] or ":" in fields[0]):
            rows.append({"destination": _address(fields[0], reveal), "gateway": _address(fields[1], reveal), "flags": fields[2]})
    return rows


def _parse_arp(text: str, reveal: bool) -> list[dict[str, Any]]:
    rows = []
    for line in text.splitlines():
        match = re.search(r"\(([^)]+)\)\s+at\s+(\S+)", line)
        if match:
            rows.append({"address": _address(match.group(1), reveal), "link_address": _address(match.group(2), reveal)})
    return rows


def _mac_snapshot(runner: Runner, timeout: float, reveal: bool, reader: FileReader) -> dict[str, Any]:
    sections = {}
    for key, args, parser in (
        ("interfaces", ["ifconfig"], lambda s: _parse_ifconfig(s, reveal)),
        ("routes", ["netstat", "-rn"], lambda s: _parse_netstat(s, reveal)),
        ("neighbors", ["arp", "-an"], lambda s: _parse_arp(s, reveal)),
    ):
        output, error = _command(runner, args, timeout)
        sections[key] = _section(parser(output), error) if error is None else _section(error=error)
    dns_out, dns_error = _command(runner, ["scutil", "--dns"], timeout)
    if dns_error:
        sections["dns"] = _resolv_conf(reader, reveal)
    else:
        servers = re.findall(r"nameserver\[[0-9]+\]\s*:\s*(\S+)", dns_out or "")
        sections["dns"] = _section({"nameserver_count": len(servers), "nameservers": [_address(s, reveal) for s in servers]})
    forwarding = {}
    for label, key in (("ipv4", "net.inet.ip.forwarding"), ("ipv6", "net.inet6.ip6.forwarding")):
        output, error = _command(runner, ["sysctl", "-n", key], timeout)
        if error is None and output.strip() in ("0", "1"):
            forwarding[label] = output.strip() == "1"
    sections["forwarding"] = _section(forwarding) if forwarding else _section(error="unavailable")
    if len(forwarding) == 1:
        sections["forwarding"] = _section(forwarding, "partial_configuration", "partial")
    sections["routing_rules"] = _section(error="unavailable")
    return sections


def collect_snapshot(
    *,
    include_addresses: bool = False,
    runner: Runner = _run,
    file_reader: FileReader = _read_text,
    system: str | None = None,
    timeout: float = DEFAULT_TIMEOUT_SECONDS,
) -> dict[str, Any]:
    """Collect a best-effort local snapshot without probing external hosts."""
    if not math.isfinite(timeout) or timeout <= 0:
        raise ValueError("timeout must be a finite positive number")
    system = system or platform.system()
    if system == "Linux":
        sections = {
            "interfaces": _linux_interfaces(runner, timeout, include_addresses),
            "routes": _linux_routes(runner, timeout, include_addresses),
            "neighbors": _linux_neighbors(runner, timeout, include_addresses),
            "routing_rules": _linux_rules(runner, timeout, include_addresses),
            "forwarding": _linux_forwarding(file_reader),
            "dns": _resolv_conf(file_reader, include_addresses),
        }
    elif system == "Darwin":
        sections = _mac_snapshot(runner, timeout, include_addresses, file_reader)
    else:
        unavailable = _section(error="unsupported_platform")
        sections = {name: unavailable for name in ("interfaces", "routes", "neighbors", "routing_rules", "forwarding", "dns")}
    return {
        "schema_version": 1,
        "captured_at": datetime.now(timezone.utc).isoformat(),
        "platform": system,
        "privacy": {"addresses_included": bool(include_addresses)},
        "sections": sections,
    }


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Read-only local network configuration snapshot")
    parser.add_argument("--include-addresses", action="store_true", help="include local IP and link-layer addresses in JSON output")
    parser.add_argument("--timeout", type=float, default=DEFAULT_TIMEOUT_SECONDS, help="maximum seconds per OS utility (default: 3)")
    args = parser.parse_args(argv)
    try:
        snapshot = collect_snapshot(include_addresses=args.include_addresses, timeout=args.timeout)
    except ValueError as exc:
        parser.error(str(exc))
    json.dump(snapshot, sys.stdout, indent=2, sort_keys=True)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
