import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "package/bin/diagnose.sh"


class PrivilegedCollectorTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.fixture = Path(self.temp.name)
        self.bin = self.fixture / "bin"
        self.bin.mkdir()
        self.script = self.fixture / "diagnose.sh"
        # Redirect the trusted Android PATH to synthetic allowlisted commands.
        source = SCRIPT.read_text().replace(
            "PATH=/system/bin:/system/xbin:/data/nemesis/bin",
            f"PATH={self.bin}",
        ).replace(
            "/data/nemesis/apps/5w.bluelink.tethering/bin/topology.awk",
            str(SCRIPT.with_name("topology.awk")),
        ).replace(
            "/data/nemesis/apps/5w.bluelink.tethering/bin/relationships.awk",
            str(SCRIPT.with_name("relationships.awk")),
        )
        self.script.write_text(source)
        self.put("id", "#!/bin/sh\necho 0\n")
        self.put("getprop", "#!/bin/sh\ncase \"$1\" in ro.build.version.sdk) echo 19;; sys.kp.aa_ap) echo true;; esac\n")
        self.put("timeout", "#!/bin/sh\nshift\nexec \"$@\"\n")
        self.put("true", "#!/bin/sh\nexit 0\n")
        self.put("ip", self.ip_fixture())
        self.put("iptables-save", "#!/bin/sh\ncat <<'OUT'\n*filter\n:INPUT ACCEPT [0:0]\n-A INPUT -s 10.99.0.1/24 -j ACCEPT\nCOMMIT\n*nat\n:POSTROUTING ACCEPT [0:0]\n-A POSTROUTING -o wlan0 -j MASQUERADE\nCOMMIT\n*mangle\n:PREROUTING ACCEPT [0:0]\nCOMMIT\nOUT\n")
        self.put("ip6tables-save", "#!/bin/sh\ncat <<'OUT'\n*filter\n:INPUT ACCEPT [0:0]\n-A INPUT -s 2001:db8::1 -j ACCEPT\nCOMMIT\nOUT\n")
        self.put("iw", self.iw_fixture())
        self.put("ps", "#!/bin/sh\ncat <<'OUT'\nUSER NAME\nroot korea.projection.app\nroot dnsmasq\nsystem system_server\nOUT\n")
        self.put("dumpsys", "#!/bin/sh\necho ' versionName=1.2.3'\n")
        self.put("service", "#!/bin/sh\ncase \"$*\" in 'check connectivity') echo 'Service connectivity: found';; 'check network_management') echo 'Service network_management: not found';; esac\n")
        self.put("ndc", self.ndc_fixture())
        cat = shutil.which("cat")
        if cat:
            (self.bin / "cat").symlink_to(cat)
        awk = shutil.which("awk")
        if awk:
            (self.bin / "awk").symlink_to(awk)

    def tearDown(self):
        self.temp.cleanup()

    def put(self, name, content):
        path = self.bin / name
        path.write_text(content)
        path.chmod(0o755)

    @staticmethod
    def ip_fixture():
        return """#!/bin/sh
case "$*" in
  '-o link show') echo '2: wlan0: <BROADCAST,UP,LOWER_UP> mtu 1500'; echo '3: rmnet_data0: <UP> mtu 1500';;
  '-o -4 address show') echo '2: wlan0 inet 192.0.2.9/24 scope global wlan0';;
  '-o -6 address show') echo '3: rmnet_data0 inet6 2001:db8::1/64 scope global';;
  '-4 route show table all') echo 'default via 192.0.2.1 dev wlan0'; echo '10.0.0.0/8 dev rmnet_data0 table 100';;
  '-6 route show table all') echo 'default via fe80::1 dev rmnet_data0';;
  '-4 rule show') echo '100: from all fwmark 0x10/0xff iif wlan0 lookup 100';;
  '-6 rule show') echo '100: from all oif wlan0 lookup 101';;
  '-4 neigh show') echo '192.0.2.9 dev wlan0 lladdr aa:bb:cc:dd:ee:ff REACHABLE';;
  '-6 neigh show') echo 'fe80::2 dev rmnet_data0 lladdr 00:11:22:33:44:55 STALE';;
  *) exit 1;;
esac
"""

    @staticmethod
    def iw_fixture():
        return """#!/bin/sh
if [ "$*" = 'dev' ]; then
cat <<'OUT'
phy#0
 Interface wlan0
  type AP
phy#1
 Interface wlan1
  type managed
OUT
elif [ "$*" = 'dev wlan0 station dump' ]; then
 echo 'Station aa:bb:cc:dd:ee:ff (on wlan0)'
elif [ "$*" = 'list' ]; then
 echo ' Band 1:'
 echo '  Supported interface modes:'
 echo '   * managed'
 echo '   * AP'
fi
"""

    def run_script(self, *args):
        env = dict(os.environ, PATH=str(self.bin))
        return subprocess.run(["/bin/sh", str(self.script), *args], env=env,
                              text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              timeout=10, check=False)

    def ndc_fixture(self):
        log = self.fixture / "ndc.calls"
        return f'''#!/bin/sh
echo "$*" >> '{log}'
case "$*" in
  'tether status') echo '210 0 Tethering started';;
  'tether interface list') echo '111 0 wlan0';;
  'tether dns list') echo '112 0 192.0.2.1';;
  *) exit 1;;
esac
'''

    def test_synthetic_root_android_run_emits_private_safe_json_lines(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        rows = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertTrue(rows)
        self.assertEqual(rows[-1]["id"], "collector_end")
        self.assertEqual({"id", "source", "status", "summary"}, set(rows[0]))
        self.assertTrue(all(row["status"] in {"ok", "unsupported", "permission_denied", "failed"} for row in rows))
        output = result.stdout
        for secret in ("192.0.2.1", "192.0.2.9", "fe80::1", "aa:bb:cc:dd:ee:ff",
                       "2001:db8::1", "korea.projection.app"):
            self.assertNotIn(secret, output)
        by_id = {row["id"]: row for row in rows}
        self.assertIn("default4_type=wifi", by_id["routes"]["summary"])
        self.assertIn("default6_type=cellular", by_id["routes"]["summary"])
        self.assertIn("ap_stations=1", by_id["wireless"]["summary"])
        self.assertIn("ipv4_filter=1", by_id["firewall"]["summary"])
        self.assertIn("ipv4_nat=1", by_id["firewall"]["summary"])
        self.assertIn("rx_marks4=1", by_id["routing_rules"]["summary"])
        self.assertIn("mark=0x10,mask=0xff", by_id["ipv4_rule_1"]["summary"])
        self.assertIn("ipv4_records=1", by_id["addresses"]["summary"])
        self.assertIn("connectivity=present", by_id["android_services"]["summary"])
        self.assertIn("network_management=absent", by_id["android_services"]["summary"])
        self.assertIn("korea_projection_app=1.2.3", by_id["packages"]["summary"])
        self.assertIn("rel_tether_1", by_id)
        self.assertIn("rel_tether_1", result.stdout)
        calls = (self.fixture / "ndc.calls").read_text().splitlines()
        self.assertEqual(calls, ["tether status", "tether interface list", "tether dns list"])
        self.assertNotRegex(result.stdout, r"(?i)tether (start|stop|enable|disable)")

    def test_failed_probe_is_unknown_and_never_reported_as_zero(self):
        self.put("ip", "#!/bin/sh\ncase \"$*\" in '-4 route show table all') exit 1;; *) echo '2: wlan0: <UP>'; exit 0;; esac\n")
        result = self.run_script()
        rows = {row["id"]: row for row in map(json.loads, result.stdout.splitlines())}
        self.assertEqual(rows["routes"]["status"], "failed")
        self.assertIn("ipv4=unknown", rows["routes"]["summary"])
        self.assertEqual(rows["relationship_input_routes4"]["status"], "failed")
        self.assertNotIn("rel_routes4_summary", rows)

    def test_ndc_aosp_unsupported_codes_are_not_treated_as_empty_success(self):
        self.put("ndc", "#!/bin/sh\ncase \"$*\" in 'tether status') echo '111 0 Command not recognized';; 'tether interface list') echo '112 0 Tethering unsupported';; 'tether dns list') echo '111 0 Command not recognized';; esac\n")
        result = self.run_script()
        rows = {row["id"]: row for row in map(json.loads, result.stdout.splitlines())}
        self.assertEqual(rows["netd_tether_feature"]["status"], "unsupported")
        self.assertIn("availability=unsupported", rows["netd_tether_feature"]["summary"])
        self.assertNotIn("rel_tether_summary", rows)
        self.assertEqual(rows["relationship_input_tether"]["status"], "unsupported")

    def test_ndc_unknown_response_code_is_failed(self):
        self.put("ndc", "#!/bin/sh\necho '500 0 Internal error'\n")
        result = self.run_script()
        rows = {row["id"]: row for row in map(json.loads, result.stdout.splitlines())}
        self.assertEqual(rows["netd_tether_feature"]["status"], "failed")
        self.assertEqual(rows["relationship_input_tether"]["status"], "failed")

    def test_ndc_empty_list_response_is_supported_and_missing_probe_is_explicit(self):
        self.put("ndc", "#!/bin/sh\necho '200 0'\n")
        (self.bin / "iw").unlink()
        result = self.run_script()
        rows = {row["id"]: row for row in map(json.loads, result.stdout.splitlines())}
        self.assertEqual(rows["netd_tether_feature"]["status"], "ok")
        self.assertIn("state=unknown", rows["netd_tether_feature"]["summary"])
        self.assertEqual(rows["relationship_input_stations"]["status"], "unsupported")
        self.assertEqual(rows["relationship_input_iwdev"]["status"], "unsupported")
        self.assertNotIn("rel_stations_summary", rows)

    def test_rejects_all_external_arguments_without_running_probes(self):
        result = self.run_script("ip", "route")
        rows = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(rows[0]["id"], "invocation")
        self.assertEqual(rows[0]["status"], "failed")
        self.assertEqual(rows[-1]["id"], "collector_end")
        self.assertEqual(len(rows), 2)

    def test_nonroot_host_is_rejected_before_device_probes(self):
        self.put("id", "#!/bin/sh\necho 501\n")
        result = self.run_script()
        rows = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(rows[0]["id"], "host_guard")
        self.assertEqual(rows[0]["status"], "permission_denied")
        self.assertEqual(rows[-1]["id"], "collector_end")
        self.assertEqual(len(rows), 2)


if __name__ == "__main__":
    unittest.main()
