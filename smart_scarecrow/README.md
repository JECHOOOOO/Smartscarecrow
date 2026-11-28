# Smart Scarecrow Mobile

Flutter prototype for the IoT Smart Solar-Powered Scarecrow and Rice Field
Monitoring System.

## Current prototype

- Mobile dashboard based on the supplied design reference
- Local environmental sensor placeholders
- Real rice-field test image copied from the Raspberry Pi
- Validated Gemini Vision result: `PEST_INFESTED` with 95% confidence
- Analysis details, alerts, and local notification settings
- No mobile-to-Pi or mobile-to-Firebase data connection yet

The mobile project is stored only on the Windows development computer. No app
source files are copied to the Raspberry Pi.

## Run from VS Code

Open this folder in VS Code, choose an available Flutter device from the status
bar, then press `F5`.

For the current Windows setup, Microsoft Edge is available:

```powershell
flutter run -d edge
```

Once an Android phone with USB debugging is connected, choose it from the VS
Code device picker and press `F5`. A debug APK can also be built with:

```powershell
flutter build apk --debug
```

The generated APK is located at
`build/app/outputs/flutter-apk/app-debug.apk`.

## Run checks

```powershell
flutter analyze
flutter test
```

## Android requirement

Flutter is installed, but the Android SDK is not installed yet. Before running
on a physical Android phone or producing an APK, install the Android SDK and
accept its licenses, then verify that `flutter doctor -v` shows a working
Android toolchain.
