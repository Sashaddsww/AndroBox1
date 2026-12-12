# andro_box

A Flutter app, run on this device by the Dart plugin's Flutter player.

- `lib/main.dart` is the app. Press Run: it starts in the player, and every file you save hot-reloads
  into it, keeping its state. In the Run console, type `r` to hot reload, `R` to restart, `q` to quit.
- Functions marked `@Preview` show in "Preview widgets" in the Run menu: every preview in `lib/` in one
  gallery, hot-reloading as you save.
- Add packages in `pubspec.yaml`; saving it runs `pub get` and restarts the app. Packages with their own
  Android code (plugins) do not work in the player.
- `android/app` is the app's Android side. Run Debug builds an APK that installs and runs without the
  player, in Flutter's debug mode; Run Release compiles the app ahead of time to machine code, as
  `flutter build apk --release` does, for a smaller, faster APK. Either is for this device's ABI, and
  the module's manifest, theme and icon are ordinary Android files.
