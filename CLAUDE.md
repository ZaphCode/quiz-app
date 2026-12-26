# QuizApp

Native macOS SwiftUI app (no sandbox). Quizzes live in the PWA's repo, `~/Development/react/quizzes-pwa/quizzes/` (default quizzes folder, the only copy): never add them here. The home screen's cloud button commits and pushes them to its `main`, which deploys the PWA (`Store/QuizPublisher.swift`). Their format is `SCHEMA.md` in that folder, mirrored in `QuizApp/AI/SchemaGuide.swift` (keep both in sync).

## Versioning (always do this)

The version lives in `QuizApp.xcodeproj/project.xcproj`: `MARKETING_VERSION` (semver) and `CURRENT_PROJECT_VERSION` (build number). The app shows it as `v1.1.0 (2)` in the home window subtitle and in Settings → General.

Every time the app is rebuilt for the user (`make install`) with new changes:

1. Bump `CURRENT_PROJECT_VERSION` by 1 (always, it never goes back).
2. Bump `MARKETING_VERSION`: **patch** for fixes and small tweaks, **minor** for new features, **major** only if the user asks.
3. Add an entry at the top of `CHANGELOG.md` (version, date, short bullets in Spanish).
4. Commit with the bump (message `vX.Y.Z (build N): …`) and tag it `vX.Y.Z`.
5. `make install`: builds, quits the running QuizApp and relaunches the new build (the Dock one, in DerivedData/Debug).

`make version` prints the current version.

## Commits

No `Co-Authored-By` / Claude attribution trailers.
