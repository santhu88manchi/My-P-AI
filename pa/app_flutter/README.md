# pa_app_flutter

Flutter shell for PA with an offline-first rule.

## Offline Rule

- Production app does not request `android.permission.INTERNET`.
- App startup installs `PaOfflineHttpOverrides`, which blocks outbound HTTP to
  non-localhost hosts.
- Debug/profile Android manifests retain `INTERNET` permission only for Flutter
  dev tooling (hot reload, debugger transport), not product behavior.
- Offline guard is verified by tests:
  - `test/offline_mode_test.dart`
  - `test/offline_policy_test.dart`
