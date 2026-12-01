# Open Jellyfin trailers in SmartTube on Android TV 14

Tested: 2026-12-01

## Symptoms

Jellyfin trailers opened an Android chooser offering TV Bro and Downloader, but not SmartTube. The official YouTube app was disabled. The SmartTube ATV bridge installation also failed when it attempted to uninstall YouTube.

## Tested environment

- TCL 75C6K Google TV, Android 14 (SDK 34)
- SmartTube Stable 32.80, package `org.smarttube.stable`
- ADB 34.0.5 on Linux

## Diagnosis

Enable wireless debugging temporarily and connect a trusted ADB client using the pairing and connection ports shown on the TV. Check the connection with `adb devices -l`.

```sh
adb shell cmd package query-activities --brief -a android.intent.action.VIEW -d 'https://www.youtube.com/watch?v=12345678901'
adb shell pm get-app-links --user 0 org.smarttube.stable
```

SmartTube appeared in the activity query and successfully played a video when explicitly targeted, but the normal Android chooser excluded it. The domain selection output showed all four YouTube domains under `Disabled`, even though verification link handling was allowed.

## Fix

For the tested package and Android user:

```sh
adb shell pm set-app-links-user-selection --user 0 --package org.smarttube.stable true all
```

Verify:

```sh
adb shell pm get-app-links --user 0 org.smarttube.stable
```

Expected selection state:

```text
Enabled:
  youtu.be
  m.youtube.com
  youtube.com
  www.youtube.com
```

Launch a trailer from Jellyfin. On the tested TV, this worked and opened SmartTube directly. No bridge, root, additional app or Jellyfin modification was needed.

## Rollback

For the original configuration where all four domains were disabled, the inverse command is:

```sh
adb shell pm set-app-links-user-selection --user 0 --package org.smarttube.stable false all
```

Rollback was not tested. If your initial selection differs, record it first and restore only the domains you changed. Disable wireless debugging when finished.

## Scope

This changes Android's handling of supported YouTube links system-wide for the selected user, not just Jellyfin. Other SmartTube variants may use different package names. Check the package and initial domain selection before applying the fix. Other Android versions and TV models have not been tested.
