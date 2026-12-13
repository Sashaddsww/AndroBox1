# Optional local Cuttlefish staging (not committed)

This repository-side directory is only for a developer environment where the agent can inspect local files. It is not the folder on the Android phone. The Android app exposes its own app-specific path in its runtime screen (`Android/data/com.androbox.app/files/cuttlefish`).

If you do stage archives in this checkout, use these names:

- `aosp_cf_arm64_only_phone-img-14654133.zip`
- `cvd-host_package.tar.gz`

The archive files are explicitly ignored by Git. Do not copy these multi-gigabyte inputs into `assets/` or APK packaging. Derived boot-disk test outputs belong under the ignored `build/cuttlefish/` directory and must not be committed either.
