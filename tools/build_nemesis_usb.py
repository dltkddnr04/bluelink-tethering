"""Build a NEMESIS 1.16.9 USB archive from a signed console diagnostics APK."""

import argparse
import io
from pathlib import Path
import re
import subprocess
from tempfile import NamedTemporaryFile
from zipfile import ZIP_STORED, ZipFile, ZipInfo


APP_ID = "com.nemesis.bluelinktethering"
ACTIVITY = APP_ID + ".MainActivity"
PACKAGE_ID = "5w.bluelink.tethering"
APK_PATH = "app/diagnostics.apk"
COLLECTOR_PATH = "bin/diagnose.sh"
TOPOLOGY_PATH = "bin/topology.awk"
RELATIONSHIPS_PATH = "bin/relationships.awk"
PACKAGE_SOURCE = Path(__file__).resolve().parents[1] / "package"
COLLECTOR_SOURCE = PACKAGE_SOURCE / COLLECTOR_PATH
PACKAGE_PATH = f"packages/{PACKAGE_ID}.zip"


def zip_bytes(entries):
    output = io.BytesIO()
    with ZipFile(output, "w") as archive:
        for name, content in entries:
            # Use a fixed timestamp and store entries for stable output across hosts.
            member = ZipInfo(name, (1980, 1, 1, 0, 0, 0))
            member.create_system = 3
            member.external_attr = 0o100644 << 16
            member.compress_type = ZIP_STORED
            archive.writestr(member, content)
    return output.getvalue()


def build_usb(apk, version):
    if not re.fullmatch(r"[0-9]+(?:\.[0-9]+)+", version):
        raise ValueError("APK versionName must be a dotted numeric package version")
    descriptor = f"""[nemesis]
version=1.1
id={PACKAGE_ID}
name=Bluelink Tethering Diagnostics
type=application
package-version={version}
short-desc=Read-only network diagnostics

[app.0]
kind=apk
path={APK_PATH}
package={APP_ID}
component={APP_ID}/{ACTIVITY}
"""
    package = zip_bytes([
        ("NEMESIS.data", descriptor.encode()),
        (APK_PATH, apk),
        (COLLECTOR_PATH, COLLECTOR_SOURCE.read_bytes()),
        (TOPOLOGY_PATH, (PACKAGE_SOURCE / TOPOLOGY_PATH).read_bytes()),
        (RELATIONSHIPS_PATH, (PACKAGE_SOURCE / RELATIONSHIPS_PATH).read_bytes()),
    ])
    usb_descriptor = f"[nemesis]\nversion=1.0\ntype=install\npath={PACKAGE_PATH}\n"
    return zip_bytes([("NEMESIS.data", usb_descriptor.encode()), (PACKAGE_PATH, package)])


def checked_version(apk, build_tools):
    subprocess.run(
        [str(build_tools / "apksigner"), "verify", "--min-sdk-version", "19", str(apk)],
        check=True,
        timeout=30,
    )
    badging = subprocess.run(
        [str(build_tools / "aapt"), "dump", "badging", str(apk)],
        check=True,
        timeout=30,
        capture_output=True,
        text=True,
    ).stdout
    package = re.search(r"^package: name='([^']+)' versionCode='[^']+' versionName='([^']+)'", badging, re.M)
    launcher = re.search(r"^launchable-activity: name='([^']+)'", badging, re.M)
    minimum_sdk = re.search(r"^sdkVersion:'([0-9]+)'", badging, re.M)
    if not package or package[1] != APP_ID or not launcher or launcher[1] != ACTIVITY:
        raise ValueError("APK must contain the Bluelink diagnostics launcher")
    if not minimum_sdk or int(minimum_sdk[1]) > 19:
        raise ValueError("APK must support Android API 19")
    return package[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apk", type=Path, required=True)
    parser.add_argument("--build-tools", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    arguments = parser.parse_args()
    try:
        apk = arguments.apk.resolve(strict=True)
        if apk == arguments.output.resolve():
            raise ValueError("output must be different from the input APK")
        version = checked_version(apk, arguments.build_tools.resolve(strict=True))
        completed_archive = build_usb(apk.read_bytes(), version)
        # Commit the output only after the full archive is ready.
        with NamedTemporaryFile(dir=arguments.output.parent, delete=False) as temporary:
            temporary_path = Path(temporary.name)
            try:
                temporary.write(completed_archive)
                temporary.close()
                temporary_path.replace(arguments.output)
            finally:
                temporary_path.unlink(missing_ok=True)
    except (OSError, subprocess.SubprocessError, ValueError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
