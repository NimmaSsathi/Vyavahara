# ADR 0002: Supporting packages

Status: Accepted

## Context
The SRS fixes the stack, but several packages it needs are not named. A new package needs an approved ADR (see CONTRIBUTING.md).

## Decision
Approved now:
- `material_ui`: Flutter's Material library, moved out of the SDK, because `package:flutter/material.dart` is deprecated. Already in use.
- For M1: `drift`, `drift_dev`, `sqlite3`, `path_provider`, `path`, `uuid` (device-generated ids) and `flutter_secure_storage` (database key, SEC-03).

Approved when their milestone starts, each with a short note then (the package choice is proposed at that point, not now):
- Fingerprint unlock and argon2id PIN hashing (M2, SEC-04).
- Connectivity detection and background sync (M4, NFR-11).
- Image picking and compression to 100 KB or less (API-06).
- Local notifications for the closing-time summary (FR-DY-04).
- Firebase Crashlytics (M7). Firebase Cloud Messaging stays deferred, because no requirement needs push.

## Consequences
Transitive packages pulled in by generators (for example `freezed_annotation`) must not be used directly.