# Android console diagnostics

This is a standalone Java Android application with minimum API 19 (Android 4.4 / KitKat), compiled against API 35. It provides a launcher Activity that reads the active connectivity summary and the IP addresses of visible, up network interfaces. It does not configure the network, perform connectivity probes, or use hidden APIs. Target API 28 retains legacy behavior for the sideloaded vehicle console app; it is not distributed through Google Play.

The app ID is `com.nemesis.bluelinktethering`; the launcher component is `com.nemesis.bluelinktethering/.MainActivity`. NEMESIS package metadata can use `kind=apk`, `package=com.nemesis.bluelinktethering`, and the explicit component above. The expected debug APK is `app/build/outputs/apk/debug/app-debug.apk` after a Gradle build.

The manifest requests only `ACCESS_NETWORK_STATE`. AP ownership, associated client lists, DHCP leases, and authorization to share an upstream are explicitly reported as unavailable. A normal third-party app cannot establish those facts through the public APIs used here.

The JSON export uses Android's `ACTION_CREATE_DOCUMENT` picker and writes only to the destination the user selects. Whether the vehicle exposes a USB drive through a document provider remains an on-device validation gate.

Build from this directory with an Android SDK that includes platform 35:

```sh
./gradlew assembleDebug
```
