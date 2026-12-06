# Android console diagnostics

This is a standalone Java Android application with minimum API 19 (Android 4.4 / KitKat), compiled against API 35. It reads coarse Android connectivity state and invokes the installed NEMESIS collector using a fixed command in a background worker. It does not configure the network, perform connectivity probes, read raw addresses, or use hidden Android APIs. Target API 28 retains legacy behavior for the sideloaded vehicle console app; it is not distributed through Google Play.

The app ID is `com.nemesis.bluelinktethering`; the launcher component is `com.nemesis.bluelinktethering/.MainActivity`. NEMESIS package metadata can use `kind=apk`, `package=com.nemesis.bluelinktethering`, and the explicit component above. The expected debug APK is `app/build/outputs/apk/debug/app-debug.apk` after a Gradle build.

The manifest requests only `ACCESS_NETWORK_STATE`. The collector is invoked only through `/system/xbin/nemesis root -c` with the fixed installed script path `/data/nemesis/apps/5w.bluelink.tethering/bin/diagnose.sh`. There are no user, UI, Intent, or environment arguments. The UI validates bounded line JSON (`id`, `source`, `status`, `summary`) and omits likely address, MAC, SSID, and credential details. Its status vocabulary is `ok`, `unsupported`, `permission_denied`, and `failed`; it limits execution to 120 seconds and requires the collector completion marker. AP ownership, associated client lists, DHCP leases, and authorization to share an upstream are explicitly reported as unavailable to public Android APIs.

The app lets the operator label explicit captures as `initial`, `carplay_connected`, `comma_wifi_attempt`, or `simultaneous`. It keeps up to 16 captures in the app's private files directory, with UUID capture IDs, UTC timestamps, and validated check rows. The UI browses saved captures and requires an explicit delete before collecting beyond the history limit; private-storage failures are shown in the status line. Export uses Android's `ACTION_CREATE_DOCUMENT` picker and writes `{schema_version:2,captures:[{capture_id,phase,generated_at,checks:[...]}]}` to the selected destination. Whether the vehicle exposes a USB drive through a document provider remains an on-device validation gate.

The collector output limit is 512 KiB per run and the Android parser accepts at most 1,400 check rows. On Android 5.0+, framework checks add per-network snapshot-local IDs, numeric interface indices, and allowlisted transport/capability flags; interface names are only used locally to resolve ifindices and are never emitted. Earlier Android versions explicitly mark that network detail unsupported.

Build from this directory with an Android SDK that includes platform 35:

```sh
./gradlew assembleDebug
```
