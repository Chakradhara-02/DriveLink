# Toolchain

| Component | Baseline |
| --- | --- |
| Flutter | 3.50.4 stable with bundled Dart 3.14.4 |
| Android | SDK Platform 36, Build Tools 36.0.0, NDK 28.2.13676358 |
| Android build | Gradle 9.5.0, Android Gradle Plugin 9.3.1, Android Studio JDK 21 |
| Python | CPython 3.12–3.14 |
| Windows desktop | PySide6 Essentials 6.12.1 |
| Python packaging | Setuptools 84.2.1, pinned in `pc_receiver/pyproject.toml` |

Flutter and Dart come from the same SDK distribution. The Android project uses a Java activity to launch Flutter, with Gradle and AGP versions from Flutter 3.50.4's Android template. AGP 9.3 requires Gradle 9.5.0, and Gradle 9.5.0 supports JDK 21. Install the Android packages in SDK Manager and make the Windows Android SDK available to Flutter. Run `flutter doctor -v` to inspect the selected SDK and JDK. [Flutter SDK archive](https://docs.flutter.dev/install/archive), [AGP 9.3 requirements](https://developer.android.com/build/releases/agp-9-3-0-release-notes), [Gradle Java compatibility](https://docs.gradle.org/current/userguide/compatibility.html).

Dart packages are resolved in `mobile_app/pubspec.lock`, including Material UI 1.14.0 and Flutter lints 6.0.0. Widget tests use the SDK's `flutter_test` package. [Material library](https://pub.dev/packages/material_ui), [Flutter lints](https://pub.dev/packages/flutter_lints).

The Android motion adapter uses `sensors_plus` 7.1.1. Its published minimums are Flutter 3.19, Dart 3.3, Java 17, AGP 8.12.1, and Gradle 8.13. The DriveLink toolchain satisfies those minimums. [sensors_plus requirements](https://pub.dev/packages/sensors_plus/versions/7.1.1) · [Android sensor axes and units](https://developer.android.com/reference/android/hardware/SensorEvent) · [Android display rotation](https://developer.android.com/reference/android/view/Display#getRotation()).

The receiver uses Python's TLS and HMAC modules and `cryptography` 51.0.1 for certificate generation. Flutter uses Dart's TLS implementation and `crypto` 3.0.8 for certificate fingerprints and packet tags. The Python `desktop` extra includes the Qt Widgets runtime and desktop test libraries. The lockfile supports `uv sync --locked --extra desktop`. [PySide6 Essentials on PyPI](https://pypi.org/project/PySide6-Essentials/6.12.1/) · [Python cryptography on PyPI](https://pypi.org/project/cryptography/51.0.1/) · [Dart crypto](https://pub.dev/packages/crypto).

The vJoy backend uses Python's `ctypes` with the x64 vJoy 2.2.2.0 feeder SDK ABI. It checks that the locally installed driver is enabled and matches the DLL version. See the [Windows vJoy guide](vjoy-windows.md) for compatibility and hardware verification.

The optional Windows x64 telemetry plugin uses CMake 3.20 or later, a C++17 compiler, and the official SCS Telemetry SDK 1.17 headers. Its plugin entry point uses Telemetry API 1.01. [Plugin setup](ets2-telemetry.md) · [SCS Telemetry SDK](https://modding.scssoft.com/wiki/Documentation/Engine/SDK/Telemetry).
