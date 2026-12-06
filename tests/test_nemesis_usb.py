import configparser
import io
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch
from zipfile import ZipFile

from tools.build_nemesis_usb import (
    ACTIVITY, APK_PATH, APP_ID, COLLECTOR_PATH, COLLECTOR_SOURCE, PACKAGE_ID,
    PACKAGE_PATH, PACKAGE_SOURCE, RELATIONSHIPS_PATH, TOPOLOGY_PATH, build_usb, checked_version,
)


def read_descriptor(archive):
    descriptor = configparser.ConfigParser()
    descriptor.read_string(archive.read("NEMESIS.data").decode())
    return descriptor


class NemesisUsbTest(unittest.TestCase):
    def test_archive_layout_and_descriptor(self):
        apk = b"test fixture"
        result = build_usb(apk, "0.1.0")
        self.assertEqual(result, build_usb(apk, "0.1.0"))
        with ZipFile(io.BytesIO(result)) as usb:
            usb_descriptor = read_descriptor(usb)
            self.assertEqual(usb.namelist(), ["NEMESIS.data", PACKAGE_PATH])
            self.assertEqual(usb_descriptor["nemesis"]["type"], "install")
            self.assertEqual(usb_descriptor["nemesis"]["path"], PACKAGE_PATH)

            with ZipFile(io.BytesIO(usb.read(PACKAGE_PATH))) as package:
                self.assertEqual(package.namelist(), ["NEMESIS.data", APK_PATH, COLLECTOR_PATH, TOPOLOGY_PATH, RELATIONSHIPS_PATH])
                self.assertEqual(package.read(APK_PATH), apk)
                self.assertEqual(package.read(COLLECTOR_PATH), COLLECTOR_SOURCE.read_bytes())
                self.assertEqual(package.read(TOPOLOGY_PATH), (PACKAGE_SOURCE / TOPOLOGY_PATH).read_bytes())
                self.assertEqual(package.read(RELATIONSHIPS_PATH), (PACKAGE_SOURCE / RELATIONSHIPS_PATH).read_bytes())
                descriptor = read_descriptor(package)
                self.assertEqual(descriptor.sections(), ["nemesis", "app.0"])
                self.assertEqual(descriptor["nemesis"]["id"], PACKAGE_ID)
                self.assertEqual(descriptor["nemesis"]["package-version"], "0.1.0")
                self.assertEqual(descriptor["app.0"]["kind"], "apk")
                self.assertEqual(descriptor["app.0"]["path"], APK_PATH)
                self.assertEqual(descriptor["app.0"]["package"], APP_ID)
                self.assertEqual(descriptor["app.0"]["component"], f"{APP_ID}/{ACTIVITY}")

    def test_rejects_descriptor_injection_in_version(self):
        with self.assertRaises(ValueError):
            build_usb(b"test fixture", "0.1.0\n[service.0]")

    def test_metadata_must_match_app_and_platform(self):
        apk = Path("/example/console.apk")
        tools = Path("/example/build-tools")
        for api, activity, error in (
            (19, ACTIVITY, None),
            (21, ACTIVITY, "must support Android API 19"),
            (19, "example.Other", "must contain the Bluelink diagnostics launcher"),
        ):
            with self.subTest(api=api, activity=activity):
                badging = (
                    f"package: name='{APP_ID}' versionCode='1' versionName='0.1.0'\n"
                    f"sdkVersion:'{api}'\n"
                    f"launchable-activity: name='{activity}'\n"
                )
                results = [
                    subprocess.CompletedProcess([], 0),
                    subprocess.CompletedProcess([], 0, stdout=badging),
                ]
                with patch("tools.build_nemesis_usb.subprocess.run", side_effect=results) as run:
                    if error:
                        with self.assertRaisesRegex(ValueError, error):
                            checked_version(apk, tools)
                    else:
                        self.assertEqual(checked_version(apk, tools), "0.1.0")
                    self.assertEqual(run.call_args_list[0].args[0], [
                        str(tools / "apksigner"), "verify", "--min-sdk-version", "19", str(apk),
                    ])


if __name__ == "__main__":
    unittest.main()
