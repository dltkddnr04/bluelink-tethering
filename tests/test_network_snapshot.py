import json
import subprocess
import unittest

from src.network_snapshot import collect_snapshot


class FakeRunner:
    def __init__(self, outputs=None, failures=None):
        self.outputs = outputs or {}
        self.failures = failures or {}
        self.calls = []

    def __call__(self, args, timeout):
        key = tuple(args)
        self.calls.append((key, timeout))
        if key in self.failures:
            raise self.failures[key]
        value = self.outputs.get(key)
        if isinstance(value, Exception):
            raise value
        if value is None:
            return subprocess.CompletedProcess(args, 1, "", "")
        return subprocess.CompletedProcess(args, 0, value, "")


class NetworkSnapshotTests(unittest.TestCase):
    def test_linux_snapshot_redacts_addresses_by_default(self):
        runner = FakeRunner({
            ("ip", "-j", "address", "show"): json.dumps([{
                "ifname": "wlan0", "flags": ["UP", "BROADCAST"], "mtu": 1500,
                "addr_info": [{"family": "inet", "local": "192.0.2.9", "prefixlen": 24}],
            }]),
            ("ip", "-j", "-4", "route", "show", "table", "all"): json.dumps([{
                "dst": "default", "gateway": "192.0.2.1", "dev": "wlan0",
                "nexthops": [{"gateway": "198.51.100.7", "dev": "wlan1", "private_payload": "SECRET_ROUTE_VALUE"}],
                "private_payload": "SECRET_ROUTE_VALUE",
            }]),
            ("ip", "-j", "-6", "route", "show", "table", "all"): "[]",
            ("ip", "-j", "-4", "neigh", "show"): json.dumps([{"dst": "192.0.2.1", "lladdr": "00:11:22:33:44:55", "dev": "wlan0", "private_payload": "SECRET_NEIGHBOR_VALUE"}]),
            ("ip", "-j", "-6", "neigh", "show"): "[]",
            ("ip", "-j", "-4", "rule", "show"): json.dumps([{"priority": 100, "src": "192.0.2.0/24", "table": 100, "private_payload": "SECRET_RULE_VALUE"}]),
            ("ip", "-j", "-6", "rule", "show"): "[]",
        })
        files = {
            "/proc/sys/net/ipv4/ip_forward": "1\n",
            "/proc/sys/net/ipv6/conf/all/forwarding": "0\n",
            "/etc/resolv.conf": "nameserver 192.0.2.53\nsearch private.example\n",
        }
        result = collect_snapshot(system="Linux", runner=runner, file_reader=files.__getitem__)
        encoded = json.dumps(result)
        self.assertNotIn("192.0.2.9", encoded)
        self.assertNotIn("192.0.2.1", encoded)
        self.assertNotIn("00:11:22:33:44:55", encoded)
        self.assertNotIn("198.51.100.7", encoded)
        self.assertNotIn("SECRET_", encoded)
        self.assertNotIn("private.example", encoded)
        self.assertEqual(result["sections"]["interfaces"]["data"][0]["addresses"][0]["address"], "[redacted]")
        self.assertEqual(result["sections"]["dns"]["data"]["nameserver_count"], 1)
        self.assertEqual(result["sections"]["forwarding"]["data"], {"ipv4": True, "ipv6": False})
        self.assertEqual(result["sections"]["routes"]["data"][0]["dst"], "default")
        self.assertEqual(result["sections"]["routes"]["data"][0]["family"], 4)
        self.assertEqual(result["sections"]["routes"]["data"][0]["nexthops"][0]["gateway"], "[redacted]")
        self.assertEqual(result["sections"]["routing_rules"]["data"][0]["src"], "[redacted]")
        self.assertTrue(all(timeout == 3.0 for _, timeout in runner.calls))

    def test_linux_explicitly_includes_local_addresses(self):
        runner = FakeRunner({("ip", "-j", "address", "show"): '[{"ifname":"eth0","flags":["UP"],"addr_info":[{"family":"inet","local":"10.0.0.4","prefixlen":24}]}]',
                             ("ip", "-j", "-4", "route", "show", "table", "all"): "[]",
                             ("ip", "-j", "-6", "route", "show", "table", "all"): "[]",
                             ("ip", "-j", "-4", "neigh", "show"): "[]",
                             ("ip", "-j", "-6", "neigh", "show"): "[]",
                             ("ip", "-j", "-4", "rule", "show"): "[]",
                             ("ip", "-j", "-6", "rule", "show"): "[]"})
        files = {"/proc/sys/net/ipv4/ip_forward": "0", "/proc/sys/net/ipv6/conf/all/forwarding": "0", "/etc/resolv.conf": "nameserver 10.0.0.1"}
        result = collect_snapshot(system="Linux", include_addresses=True, runner=runner, file_reader=files.__getitem__)
        self.assertEqual(result["sections"]["interfaces"]["data"][0]["addresses"][0]["address"], "10.0.0.4")
        self.assertEqual(result["sections"]["dns"]["data"]["nameservers"], ["10.0.0.1"])

    def test_command_failures_are_reported_without_exposing_output(self):
        runner = FakeRunner(failures={("ip", "-j", "address", "show"): subprocess.TimeoutExpired("ip", 0.1)})
        def unavailable(path):
            raise OSError("private host path")
        result = collect_snapshot(system="Linux", runner=runner, file_reader=unavailable, timeout=0.1)
        self.assertEqual(result["sections"]["interfaces"], {"status": "unavailable", "reason": "timeout"})
        self.assertNotIn("private host path", json.dumps(result))
        self.assertEqual(result["sections"]["forwarding"]["status"], "unavailable")

    def test_linux_family_failures_and_invalid_shapes_are_not_empty_success(self):
        runner = FakeRunner({
            ("ip", "-j", "-4", "route", "show", "table", "all"): "[]",
            ("ip", "-j", "-6", "route", "show", "table", "all"): "{\"unexpected\": []}",
            ("ip", "-j", "-4", "neigh", "show"): "[]",
            ("ip", "-j", "-6", "neigh", "show"): "[]",
            ("ip", "-j", "-4", "rule", "show"): "[]",
            ("ip", "-j", "-6", "rule", "show"): "[]",
        })
        files = {"/proc/sys/net/ipv4/ip_forward": "0", "/proc/sys/net/ipv6/conf/all/forwarding": "0", "/etc/resolv.conf": ""}
        result = collect_snapshot(system="Linux", runner=runner, file_reader=files.__getitem__)
        self.assertEqual(result["sections"]["routes"]["status"], "partial")
        self.assertEqual(result["sections"]["routes"]["reason"], "invalid_output")

        runner.outputs[("ip", "-j", "-6", "route", "show", "table", "all")] = "[]"
        runner.failures[("ip", "-j", "-6", "route", "show", "table", "all")] = subprocess.TimeoutExpired("ip", 1)
        result = collect_snapshot(system="Linux", runner=runner, file_reader=files.__getitem__)
        self.assertEqual(result["sections"]["routes"]["status"], "partial")
        self.assertEqual(result["sections"]["routes"]["reason"], "timeout")

    def test_mac_parser_redacts_interface_and_neighbor_addresses(self):
        runner = FakeRunner({
            ("ifconfig",): "en0: flags=8863<UP,BROADCAST> mtu 1500\n\tinet 10.1.2.3 netmask 0xffffff00\n",
            ("netstat", "-rn"): "Destination Gateway Flags\ndefault 10.1.2.1 UGSc",
            ("arp", "-an"): "? (10.1.2.1) at aa:bb:cc:dd:ee:ff on en0",
            ("scutil", "--dns"): "nameserver[0] : 10.1.2.53\n",
            ("sysctl", "-n", "net.inet.ip.forwarding"): "0\n",
            ("sysctl", "-n", "net.inet6.ip6.forwarding"): "1\n",
        })
        result = collect_snapshot(system="Darwin", runner=runner)
        self.assertTrue(result["sections"]["interfaces"]["data"][0]["up"])
        self.assertNotIn("10.1.2.3", json.dumps(result))
        self.assertNotIn("aa:bb:cc:dd:ee:ff", json.dumps(result))
        self.assertEqual(result["sections"]["forwarding"]["data"], {"ipv4": False, "ipv6": True})
        self.assertEqual(result["sections"]["routes"]["data"][0]["destination"], "default")

    def test_unsupported_platform_fails_closed_and_timeout_must_be_positive(self):
        result = collect_snapshot(system="Plan9")
        self.assertEqual(result["sections"]["dns"], {"status": "unavailable", "reason": "unsupported_platform"})
        for timeout in (0, float("inf"), float("nan")):
            with self.subTest(timeout=timeout), self.assertRaises(ValueError):
                collect_snapshot(timeout=timeout)


if __name__ == "__main__":
    unittest.main()
