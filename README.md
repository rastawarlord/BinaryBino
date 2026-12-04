# BinaryBino: Binary Analysis & Triage Workbench (iPhone)

A small SwiftUI app for triaging binaries directly on an iPhone. It uses only Apple frameworks
(SwiftUI, Foundation, UniformTypeIdentifiers, CryptoKit, plus UIKit for the clipboard and adaptive colours).
There are no third-party packages and no Capstone or C bindings.

## Folder layout

```
BinaryBino/                         <- project folder (this directory)
├── README.md                       <- this file
└── BinaryBino/                     <- single app target folder
    ├── BinaryBinoApp.swift         <- @main entry point, creates the window
    ├── ContentView.swift           <- TabView with 4 screens, Workbench state, theme, exporter
    ├── GuardrailManager.swift      <- Read / Modify / Write switches + immutable audit log
    ├── BinaryAnalyzer.swift        <- magic bytes, headers, SHA-256, entropy, strings, ARM64 + x86 hints
    └── Info.plist                  <- document types so iOS offers the app for any file
```

The `.xcodeproj` is not generated here. Create it in Xcode (steps below) and add these five files.

## Xcode setup (free Apple ID is enough for sideloading)

1. Xcode → **File → New → Project → iOS → App**. Interface: **SwiftUI**, Language: **Swift**, no Core Data, no tests.
   Product name: `BinaryBino`. Save it inside `/Users/rasta/Documents/BinaryBino/`.
2. In the target's **General** tab set **Minimum Deployments** to **iOS 17.0** (needed for `@Observable` and `onChange(of:)` with two arguments).
3. Delete the template `ContentView.swift` and `BinaryBinoApp.swift` that Xcode created.
4. Drag the five files from the `BinaryBino/` folder into the project navigator, ticking **Copy items if needed** and your target.
5. Info.plist: in the target's **Build Settings**, search `INFOPLIST_FILE` and point it at `BinaryBino/Info.plist`, and set `GENERATE_INFOPLIST_FILE` to **NO**.
   Alternatively, copy the `CFBundleDocumentTypes` block into the target's **Info** tab.
6. Select your iPhone as the run destination, then **Run**. On the iPhone, trust the developer profile under **Settings → General → VPN & Device Management**.

## What the four screens do

| Screen | Contents |
|---|---|
| **Triage** | File name, size, format, CPU, bitness, endianness, first 16 bytes, SHA-256, overall entropy, 4 KB entropy strip (red ≥ 7.2 = likely packed or encrypted), analyst notes, report export. |
| **Hex & ARM64** | Hex dump (8 bytes per row, with ASCII). Tap a byte to stage a patch, save edits, or add a note. Strings pane (ASCII or UTF-16LE, min length, filter). ARM64 decoder for 64 words at any offset, plus an x86 prefix/opcode hint. Toolbar button exports the patched binary. |
| **Permissions** | Read, Modify and Write switches (no Face ID or passcode), and the theme switcher System / Dark / Light. |
| **Audit Log** | Every guarded action, newest first, marked ALLOW or BLOCK with a timestamp and its permission family. The log is append-only. |

## Permission model

- **Read** gates the file importer, "Open in" / Share Sheet files and clipboard hex.
- **Modify** gates staging patches, saving edits and adding notes. When it is off, the app is in Read-Only Forensic Mode.
- **Write** gates every save dialog (patched binary and triage report).

Every guarded operation calls `GuardrailManager.request(_:)` first, which always writes an audit entry.
Switch positions persist across launches through `UserDefaults`.

## Format support

| Input | Detected by | Notes |
|---|---|---|
| Mach-O (iOS/macOS) | `CF FA ED FE` (and 32-bit / big-endian variants) | CPU, filetype |
| Fat Mach-O | `CA FE BA BE` | Architecture count |
| ELF (Linux/Android) | `7F 45 4C 46` | Class, endianness, machine, type |
| PE/COFF (Windows) | `MZ` plus `PE\0\0` at `e_lfanew` | Machine, PE32 or PE32+ |
| ZIP (.ipa/.apk/.jar) | `PK\x03\x04` | Extension hint, pointers to Payload/ or classes.dex |
| Raw firmware / unknown | Anything else | Use the entropy strip and strings |

Files shorter than 64 bytes are treated as raw.

## Known limits (honest list)

- **Share Sheet:** files from other apps arrive through "Open in…", which the document types enable. A true Share Extension (a second target) is not included, to keep the footprint small.
- **x86:** the hint shows prefixes and the first opcode only. It is not a disassembler.
- **ARM64:** covers B, BL, RET, NOP, SVC, MOV (register), MOVZ, ADD/SUB immediate and CMP. Anything else shows as `(unknown)` with its raw word.
- **Branch targets** are file offsets. Add the image's load address to get virtual addresses.
- **Memory:** the whole file is read into memory for hashing. Very large files (hundreds of MB) will work but use RAM.
- **Patching:** stored as an overlay of changed bytes, so the original is never copied until export.
- **Verification:** all Swift files typecheck against the iPhoneOS 26.5 SDK. The ARM64 decoder and entropy math were checked on the Mac with 19 test vectors. The UI and file-system permission flow have not been run on a device yet.

## Optional: learn reverse engineering

[docs/learn/RE-WALKTHROUGH.md](docs/learn/RE-WALKTHROUGH.md) explains each step the app takes on a binary and how to repeat it by hand. You can skip it. It starts with a consent notice: only analyze software you own or have written permission to analyze.
