# Android Application (`Android/`)

Native Android application built with **Kotlin**, **Jetpack Compose**, and **Material 3**.

- **Owner:** Android Agent (MacBook Pro)
- **Active Branch:** `dev/android`
- **Phase:** Phase 1 — Android Foundation (UI, navigation, file picker, mock device/transfer states)

## Provisional Configuration

- **Application ID:** `com.droidbridge.android`
- **Minimum SDK:** API 26
- **Compile / Target SDK:** API 36
- **Version:** `0.1.0` (`versionCode = 1`)

## Release Signing & In-Place APK Updates

To support seamless in-place APK upgrades in future releases:

1. **Keep `applicationId = "com.droidbridge.android"` unchanged** across all updates.
2. **Increment `versionCode` monotonically** for every distributed build.
3. **Sign all release builds with the same release keystore.** Never commit `.jks` / `.keystore` files or passwords to Git.
4. Provide signing credentials at build time via environment variables or `Android/local.properties` (which is gitignored):
   - `DROIDBRIDGE_KEYSTORE_PATH` / `droidbridge.signing.storeFile`
   - `DROIDBRIDGE_KEYSTORE_PASSWORD` / `droidbridge.signing.storePassword`
   - `DROIDBRIDGE_KEY_ALIAS` / `droidbridge.signing.keyAlias`
   - `DROIDBRIDGE_KEY_PASSWORD` / `droidbridge.signing.keyPassword`
5. Never uninstall an existing signed build merely to work around a signing mismatch—always preserve and reuse the original release keystore.
