# Kubell

A macOS menubar app that polls Prometheus in Kubernetes clusters directly and
fires native notifications. No Alertmanager required — cluster profiles and
alert rules are defined in the app itself.

- Multiple clusters, each with its own kubectl proxy managed by the app
- Rule fires → macOS notification, menubar badge, dashboard entry
- Triage: mark read, or silence for 1 hour / 24 hours / until resolved / forever
- Optional built-in metrics stack for clusters without Prometheus
  (Prometheus + kube-state-metrics + node-exporter in the
  `alerts-dashboard-metrics` namespace)

## Requirements

| Item | Version / install |
|---|---|
| macOS | 26.0 or later |
| Xcode | 26 (Swift 6) |
| xcodegen | `brew install xcodegen` |
| kubectl | For cluster access. Looked up in `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin` |

## Build

The `.xcodeproj` is not checked in — it is generated from `project.yml`.

```sh
# 1. Generate the Xcode project
xcodegen generate

# 2. Build
xcodebuild -project Kubell.xcodeproj -scheme Kubell \
  -configuration Debug -derivedDataPath build build

# 3. Run
open build/Build/Products/Debug/Kubell.app
```

To use the Xcode GUI instead: run `xcodegen generate`, open `Kubell.xcodeproj`,
then Run.

Re-run `xcodegen generate` only after **adding, removing, or moving** source
files. Editing existing files needs no regeneration.

## Tests

Core logic lives in the AlertsCore SPM package and is covered by Swift Testing.

```sh
cd AlertsCore && swift test
```

## Relaunch (dev loop)

The app spawns a kubectl proxy child process, so clean up both before relaunching:

```sh
pkill -x Kubell; pkill -f "kubectl proxy -p 0"; sleep 1
open build/Build/Products/Debug/Kubell.app
```

## Data locations

| File | Contents |
|---|---|
| `~/Library/Application Support/Kubell/profiles.json` | Cluster profiles and rules |
| `~/Library/Application Support/Kubell/triage.json` | Read / silenced state |

A running app overwrites these files, so quit the app before editing them by hand.

## Notes

- Menubar-only app (`LSUIElement`), so it has no Dock icon. Open the dashboard
  from the menubar popover.
- Launch at login is a toggle in Settings (⌘,). After moving the app bundle,
  turn it off and on again to re-register the new path.
- Monitoring runs only while the Mac is awake. Polling stops when it sleeps.
