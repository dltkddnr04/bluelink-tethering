import json
import re
import shutil
import subprocess
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PARSER = ROOT / "package/bin/topology.awk"
AWK = shutil.which("awk")


@unittest.skipUnless(AWK, "awk is required")
class TopologyParserTests(unittest.TestCase):
    def parse(self, family, kind, text):
        return subprocess.run(
            [AWK, "-v", f"family={family}", "-v", f"kind={kind}", "-f", str(PARSER)],
            input=text, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            check=True, timeout=5,
        )

    @staticmethod
    def rows(result):
        rows = [json.loads(line) for line in result.stdout.splitlines()]
        for row in rows:
            assert set(row) == {"id", "source", "status", "summary"}
            assert row["source"] == "ip" and row["status"] == "ok"
            assert re.fullmatch(r"[a-z0-9_]+", row["id"])
            assert re.fullmatch(r"[a-z0-9_]+=[a-z0-9_.-]+(,[a-z0-9_]+=[a-z0-9_.-]+)*", row["summary"])
        return rows

    def test_routes_are_summarized_without_addresses_or_interfaces(self):
        result = self.parse(4, "routes", """default via 192.0.2.1 dev wlan0 metric 15
10.10.4.0/24 dev rmnet_data0 table 100 proto kernel
local 10.10.4.2 dev lo table local proto kernel
""")
        rows = self.rows(result)
        self.assertEqual(len(rows), 4)
        self.assertIn("route=default", rows[0]["summary"])
        self.assertIn("table=254", rows[0]["summary"])
        self.assertIn("metric=15", rows[0]["summary"])
        self.assertIn("iface=wifi", rows[0]["summary"])
        self.assertIn("prefix=24", rows[1]["summary"])
        self.assertIn("table=100", rows[1]["summary"])
        self.assertIn("iface=cellular", rows[1]["summary"])
        self.assertIn("table=255", rows[2]["summary"])
        self.assertIn("table_local=1", rows[-1]["summary"])
        for secret in ("192.0.2.1", "10.10.4", "wlan0", "rmnet_data0"):
            self.assertNotIn(secret, result.stdout)

    def test_rules_keep_only_mark_table_priority_and_selector_presence(self):
        result = self.parse(6, "rules", """100: from all fwmark 0x10/0x00ff iif wlan0 lookup 100
200: from 2001:db8::/32 to ::/0 oif rmnet_data0 table main
""")
        rows = self.rows(result)
        self.assertEqual(len(rows), 3)
        self.assertIn("priority=100", rows[0]["summary"])
        self.assertIn("mark=0x10,mask=0x00ff", rows[0]["summary"])
        self.assertIn("iif=1", rows[0]["summary"])
        self.assertIn("table=100", rows[0]["summary"])
        self.assertIn("oif=1,from=1,to=1", rows[1]["summary"])
        self.assertIn("table=254", rows[1]["summary"])
        for secret in ("2001:db8", "rmnet_data0", "wlan0"):
            self.assertNotIn(secret, result.stdout)

    def test_each_kind_is_bounded_and_marks_truncation(self):
        route_text = "".join(f"10.0.{i}.0/24 dev eth0 table {i+1}\n" for i in range(15))
        rule_text = "".join(f"{100+i}: from all lookup {i+1}\n" for i in range(15))
        for kind, content, summary_id in (("routes", route_text, "ipv4_routes_summary"),
                                          ("rules", rule_text, "ipv4_rules_summary")):
            rows = self.rows(self.parse(4, kind, content))
            self.assertEqual(len(rows), 12)
            self.assertEqual(rows[-1]["id"], summary_id)
            self.assertIn("entries=15", rows[-1]["summary"])
            self.assertIn("truncated=1", rows[-1]["summary"])

    def test_bad_optional_fields_become_unknown_and_empty_is_explicit(self):
        rows = self.rows(self.parse(4, "routes", "default dev eth0 metric secret table strange\n"))
        self.assertIn("table=unknown", rows[0]["summary"])
        self.assertIn("metric=unknown", rows[0]["summary"])
        addresses = self.rows(self.parse(4, "addresses", """2: wlan0 inet 192.0.2.3/24 brd 192.0.2.255 scope global
2: wlan0 inet 192.0.2.4/24 scope global secondary
3: rmnet_data0 inet 198.51.100.8/32 scope global
"""))
        self.assertEqual(len(addresses), 3)
        self.assertIn("ifindex=2,family=4,prefix=24,count=2", addresses[0]["summary"])
        self.assertIn("ifindex=3,family=4,prefix=32,count=1", addresses[1]["summary"])
        for secret in ("192.0.2", "198.51.100", "wlan0", "rmnet_data0"):
            self.assertNotIn(secret, "\n".join(row["summary"] for row in addresses))
        empty = self.rows(self.parse(4, "rules", ""))
        self.assertEqual(empty[0]["summary"], "entries=0,truncated=0")


if __name__ == "__main__":
    unittest.main()
