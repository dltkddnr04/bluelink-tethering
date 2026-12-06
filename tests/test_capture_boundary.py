"""Guard the vehicle diagnostic entry points against accidental mutating probes."""

from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]
COLLECTOR = ROOT / "package/bin/diagnose.sh"
ACTIVITY = ROOT / "android/app/src/main/java/com/nemesis/bluelinktethering/MainActivity.java"


class CaptureBoundaryTests(unittest.TestCase):
    def test_nemesis_bridge_uses_only_fixed_command_and_arguments(self):
        source = ACTIVITY.read_text()
        self.assertIn('NEMESIS_BINARY = "/system/xbin/nemesis";', source)
        self.assertIn(
            'COLLECTOR_COMMAND = "/system/bin/sh /data/nemesis/apps/5w.bluelink.tethering/bin/diagnose.sh";',
            source,
        )
        self.assertEqual(
            re.findall(r"new ProcessBuilder\(([^\n]+?)\)", source),
            ['NEMESIS_BINARY, "root", "-c", COLLECTOR_COMMAND'],
        )

    def test_wrapped_queries_are_explicitly_allowlisted(self):
        lines = COLLECTOR.read_text().splitlines()
        commands = {
            line.strip().removeprefix("run_capture ")
            for line in lines
            if line.strip().startswith("run_capture ")
        }
        netd_queries = {
            line.strip().removeprefix("run_ndc_capture ")
            for line in lines
            if line.strip().startswith("run_ndc_capture ")
        }
        allowed = {
            "ip -o link show",
            *(f"ip -o -{family} address show" for family in (4, 6)),
            *(f"ip -{family} route show table all" for family in (4, 6)),
            *(f"ip -{family} rule show" for family in (4, 6)),
            *(f"ip -{family} neigh show" for family in (4, 6)),
            "iptables-save", "ip6tables-save", "iw dev", "iw list",
            'iw dev "$iface" station dump',
            "ps -A -o USER,NAME", "getprop sys.kp.aa_ap", "getprop init.svc.netd",
            "service check connectivity", "service check network_management",
            'ndc "$@"',
            'dumpsys package "$1"', "nemesis version",
        }
        self.assertEqual(commands, allowed)
        self.assertEqual(netd_queries, {"210 tether status", "111 tether interface list", "112 tether dns list"})
