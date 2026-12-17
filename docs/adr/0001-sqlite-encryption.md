# ADR 0001: Encrypt the local database with SQLite3MultipleCiphers, built in M1

Status: Accepted

## Context
SEC-03 requires the local SQLite database to be encrypted on Android, with the key held in the Android Keystore. The SRS names `sqlcipher_flutter_libs`. The current Drift documentation says that package is no longer necessary from Drift 2.32.0 and recommends bundling SQLite3MultipleCiphers through a `sqlite3` build-hook setting. The SRS plans encryption for M7, but encrypting a database that already holds data needs a risky re-key migration.

## Decision
- Use Drift's `NativeDatabase` with the `sqlite3` package configured for `sqlite3mc` (a build-hook setting in `app/pubspec.yaml`). Do not add `sqlcipher_flutter_libs`.
- Build the encrypted connection in M1, so no plaintext database ever exists on a device.
- Generate a random key on first run and keep it in `flutter_secure_storage` (Android Keystore). Never log it, sync it or put it in the repo.
- The web build keeps an unencrypted Drift database. The privacy policy (M7) must say so.
- Add a test showing that opening the database without the key fails.

## Consequences
- The SRS stack entry for `sqlcipher_flutter_libs` is superseded by this ADR.
- Adds native code per ABI. The CI APK size gate (30 MiB) watches the cost. Current arm64 release size: 16,959,294 bytes.
- Must be tried on a real phone before M1 is signed off.