# Crash report: AppSettings observation recursion (BinaryBino, Simulator)

**Date:** 2026-12-03
**App:** BinaryBino, version 1.0 (build 1), bundle `com.example.BinaryBino`
**Host:** macOS 26.7.3 (25G342), MacBookPro16,1, Xcode with iOS 26.5 Simulator
**Type:** EXC_BAD_ACCESS / SIGSEGV (infinite recursion, stack overflow)

## Reports (local, macOS DiagnosticReports)
- BinaryBino-2026-12-03-204417.ips (textSizeIndex getter, via Observation access)
- BinaryBino-2026-12-03-204429.ips (textSizeIndex didSet setter loop)
- BinaryBino-2026-12-03-204441.ips (zoom didSet setter loop)
- BinaryBino-2026-12-03-204618.ips (zoom didSet setter loop)

## Root cause
`AppSettings` is an `@Observable` class. Its `zoom` and `textSizeIndex` properties clamped their own
value inside `didSet` by assigning to the same property. The `@Observable` macro wraps the setter, so
that self-assignment re-entered the setter, which re-entered `didSet`, until the stack overflowed.

## Fix
Clamping moved into the `get`/`set` accessors over private stored values (`storedZoom`,
`storedTextSizeIndex`). The setter no longer reassigns its own property. Covered by
`SettingsTests.testZoomIsClamped` and `SettingsTests.testTextSizeIndexIsClamped`.

## Status
- Unit tests: passing after the fix (SettingsTests).
- UI suite: rerun in progress when this file was written.

## Attachments
The raw `.ips` files stay on the Mac. They contain local paths and the machine model, so review them
before attaching them to any report.
