import json
import subprocess
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PARSER = ROOT / "package/bin/relationships.awk"


def parse(text):
    result = subprocess.run(
        ["awk", "-f", str(PARSER)], input=text, text=True, capture_output=True, check=True
    )
    return [json.loads(line) for line in result.stdout.splitlines()]


class RelationshipsTests(unittest.TestCase):
  def test_aliases_prefix_membership_and_firewall_graph_are_stable(self):
    rows = parse(
        """@section addresses4
2: wlan0 inet 192.168.043.1/24 brd 192.168.43.255 scope global wlan0
@section addresses6
3: wlan0 inet6 2001:db8::1/64 scope global
@section neighbors4
192.168.43.20 dev wlan0 lladdr AA-BB-CC-DD-EE-FF REACHABLE
@section neighbors6
2001:0db8:0:0:0:0:0:20 dev wlan0 lladdr aa:bb:cc:dd:ee:ff STALE
@section iptables4
*filter
:INPUT ACCEPT [0:0]
:NEMESIS - [0:0]
-A INPUT -s 192.168.43.0/24 -j NEMESIS
-A NEMESIS -p tcp --dport 443 -j ACCEPT
@section iptables6
*filter
:INPUT ACCEPT [0:0]
-A INPUT -s 2001:db8::/64 -j DROP
"""
    )
    by_id = {row["id"]: row for row in rows}
    self.assertIn("network=net1", by_id["rel_ipv4_neighbor_1"]["summary"])
    self.assertIn("network=net2", by_id["rel_ipv6_neighbor_1"]["summary"])
    # The same station MAC written with case and separator changes has one alias.
    self.assertIn("mac_ref=mac1", by_id["rel_ipv4_neighbor_1"]["summary"])
    self.assertIn("mac_ref=mac1", by_id["rel_ipv6_neighbor_1"]["summary"])
    self.assertEqual(len([r for r in rows if r["id"].startswith("rel_fw_rule_")]), 3)
    self.assertEqual(len([r for r in rows if r["id"].startswith("rel_fw_chain_")]), 3)
    self.assertEqual(len({r["id"] for r in rows}), len(rows))
    self.assertIn("target=chain2", by_id["rel_fw_rule_1"]["summary"])
    self.assertIn("target=accept", by_id["rel_fw_rule_2"]["summary"])
    self.assertIn("action=drop", by_id["rel_fw_rule_3"]["summary"])


  def test_provider_range_and_dns_options_emit_aliases_without_raw_values(self):
    rows = parse(
        """@section addresses4
1: ap0 inet 192.168.42.1/24 scope global
@section providers
owner=kp_dnsmasq
--dhcp-range=192.168.42.20,192.168.42.80,255.255.255.0,12h
--dhcp-option=3,192.168.42.1
--dhcp-option=6,192.168.42.1,8.8.8.8
--dhcp-option=6
"""
    )
    encoded = "\n".join(json.dumps(r, sort_keys=True) for r in rows)
    self.assertIn("owner=kp_dnsmasq", encoded)
    self.assertIn("option=range,range_start_ref=ip", encoded)
    self.assertIn("network=net1,prefix=24", encoded)
    self.assertIn("option=router,state=configured,option_refs=_ip", encoded)
    self.assertIn("option=dns,state=configured,option_refs=_ip", encoded)
    self.assertIn("option=dns,state=suppressed,option_refs=none", encoded)
    for private_value in ("192.168.42.20", "192.168.42.80", "8.8.8.8"):
        self.assertNotIn(private_value, encoded)


  def test_summaries_bound_rows_and_raw_option_text_never_escapes(self):
    neighbors = "\n".join(
        f"10.0.{index // 250}.{index % 250 + 1} dev eth0 lladdr 02:00:00:00:{index // 256:02x}:{index % 256:02x} STALE"
        for index in range(600)
    )
    rows = parse(
        "@section neighbors4\n" + neighbors + "\n@section providers\nowner=netd_dnsmasq\n"
        "--dhcp-option=6,1.1.1.1\n--dhcp-option=option:secret,do-not-print\n"
    )
    self.assertLessEqual(len(rows), 505)  # 500 capped neighbor rows plus provider records and summaries.
    summary = next(r for r in rows if r["id"] == "rel_neighbors4_summary")
    self.assertEqual(summary["summary"], "entries=600,truncated=1")
    encoded = "\n".join(json.dumps(r, sort_keys=True) for r in rows)
    self.assertNotIn("do-not-print", encoded)
    self.assertNotIn("option:secret", encoded)

  def test_station_lease_neighbor_and_ordered_matches_remain_joinable(self):
    rows = parse(
        """@section addresses4
2: wlan0 inet 192.0.2.1/24 scope global
@section neighbors4
192.0.2.30 dev wlan0 lladdr 02:00:00:00:00:11 REACHABLE
@section stations
Station 02:00:00:00:00:11 (on wlan0)
@section leases
1700000000 02:00:00:00:00:11 192.0.2.30 private-host private-token
@section iptables4
*filter
:FORWARD DROP [0:0]
:OEM_FORWARD - [0:0]
-A FORWARD -i wlan0 -g OEM_FORWARD
-A OEM_FORWARD -p tcp --dport 443 -m comment --comment "private-comment --mark 0x10/private-token" -j ACCEPT
COMMIT
"""
    )
    fields = {
        row["id"]: dict(pair.split("=", 1) for pair in row["summary"].split(","))
        for row in rows
    }
    station = fields["rel_station_1"]
    lease = fields["rel_lease_1"]
    neighbor = fields["rel_ipv4_neighbor_1"]
    self.assertEqual(station["mac_ref"], lease["mac_ref"])
    self.assertEqual(station["iface"], neighbor["iface"])
    self.assertEqual(lease["mac_ref"], neighbor["mac_ref"])
    self.assertEqual(lease["ip_ref"], neighbor["ip_ref"])
    self.assertEqual(lease["network"], fields["rel_ipv4_address_1"]["network"])
    self.assertEqual(fields["rel_fw_chain_1"]["hook"], "forward")
    self.assertEqual(fields["rel_fw_rule_1"]["transfer"], "goto")
    self.assertEqual(fields["rel_fw_rule_1"]["target"], fields["rel_fw_rule_2"]["chain"])
    self.assertEqual(fields["rel_fw_rule_2"]["dport"], "443")
    self.assertEqual(fields["rel_fw_rule_2"]["mark"], "none")
    encoded = json.dumps(rows)
    for secret in ("192.0.2.30", "02:00:00:00:00:11", "private-host", "private-token", "private-comment"):
        self.assertNotIn(secret, encoded)
