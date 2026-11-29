# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability in **CmdTab**, please report it privately rather than opening a public GitHub issue:

- **GitHub Security Advisories:** Use the repository's **Security → Advisories → Report a vulnerability** form.
- **Email:** Send details (steps to reproduce, macOS version, and impact) to `leon.suvorkov@outlook.de`.

You can expect an initial response within 72 hours.

## Privacy & Local-Only Processing

CmdTab runs **100% locally** on your Mac:

- **Zero telemetry or analytics:** No usage data, crash reports, or diagnostics are collected or transmitted.
- **Zero network requests:** CmdTab does not phone home or connect to external servers.
- **Local storage only:** Preferences, workspace profiles, and auto-snap rules are stored locally in standard macOS `UserDefaults` / JSON exports.

## macOS Permissions Explained

CmdTab requests two macOS privacy permissions strictly to provide its core window-management features:

- **Accessibility (`AXUIElement` / `CGEventTap`):** Required to read window lists across apps, intercept global switcher and snapping hotkeys, and move, resize, minimize, or close windows.
- **Screen Recording (`ScreenCaptureKit`):** Required by macOS to capture live window thumbnails for the switcher preview. Frames are rendered in memory for display and are never written to disk or transmitted.
