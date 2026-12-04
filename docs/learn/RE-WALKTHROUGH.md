# Optional: How BinaryBino Reverse-Engineers a Binary

This page is optional. It explains each step the app and the helper scripts take to triage a binary, and how to repeat each step by hand. You can skip it and use the app as normal.

> **Authorization warning.** Only analyze software you own, or software you have written permission to analyze. Public, MIT-licensed or Apache-licensed samples are fine to use for practice, but read their license first. Never analyze malware outside an isolated lab. Keep your own sample copies in a scratch folder, not in the project repo.

## The samples used here

| Sample | Platform | Bits | Where it came from | Why it was picked |
|---|---|---|---|---|
| `ret2win_params` (lesson 04, 32-bit) | Linux ELF | 32 | Your `binexp` lab on dockerhost | Known-vulnerable practice binary, unstripped |
| `ret2win_params` (lesson 04, 64-bit) | Linux ELF | 64 | Your `binexp` lab on dockerhost | Same program, 64-bit calling convention |
| `WinHelloCPP.exe` | Windows PE | 32 | Ghidra's bundled exercise files on dockerhost (Ghidra is Apache 2.0) | Normal sections, GUI subsystem |
| `WallaceSrc.exe` | Windows PE | 32 | Ghidra's bundled exercise files on dockerhost | Console subsystem, relocation table |
| `revtool.exe` | Windows PE | 64 | `Buba5473/RevTool` release v1.0 on GitHub (MIT) | Packed with UPX, which teaches packer detection |

Note: `ms_flag_checker` in your CTF lab is a Linux ELF, not a Windows file, despite its name.

## Step 1: Identify the format from the magic bytes

The first bytes of a file name its format. The app reads the first 4 bytes and compares them with known values.

| Bytes | Meaning |
|---|---|
| `7F 45 4C 46` | ELF (Linux, Android) |
| `4D 5A` then `PE\0\0` at offset `0x3C` | Windows PE (`.exe`, `.dll`) |
| `CF FA ED FE` | Mach-O 64-bit (macOS, iOS) |
| `50 4B 03 04` | ZIP (`.ipa`, `.apk`) |

By hand: `xxd -l 64 sample | head` or the Hex & ARM64 tab in the app.

## Step 2: Read the header

The header says the CPU, bitness and byte order.

- **ELF:** byte 4 is the class (1 = 32-bit, 2 = 64-bit). Bytes 18-19 are `e_machine` (`0x03` x86, `0x3E` x86-64, `0xB7` AArch64).
- **PE:** the COFF `Machine` field says the CPU (`0x014C` = x86, `0x8664` = x86-64). The optional header `Magic` says 32-bit (`0x10B`) or 64-bit (`0x20B`).

Results:
- `ret2win_params` 32-bit: ELF, x86, 32-bit, little-endian.
- `ret2win_params` 64-bit: ELF, x86-64, 64-bit, little-endian.
- `WinHelloCPP.exe`: PE, machine `0x014C`, PE32, GUI subsystem.
- `WallaceSrc.exe`: PE, machine `0x014C`, PE32, console subsystem.
- `revtool.exe`: PE, machine `0x8664`, PE32+, console subsystem.

## Step 3: Fingerprint with a hash

A SHA-256 hash identifies the exact bytes. Two people with the same hash have the same file.

```bash
shasum -a 256 sample.exe
```

The app computes this in the Triage tab. Results:
- `ret2win_params` 32-bit: `689da776...4721`
- `ret2win_params` 64-bit: `bf15d1e2...0c977`
- `WallaceSrc.exe`: `168a175c...8ab`
- `WinHelloCPP.exe`: `7a98a934...8202`
- `revtool.exe`: `442126d0...72c8`

## Step 4: Check sections and entropy

A binary is split into sections. Code lives in `.text`, read-only data in `.rdata`, and writable data in `.data`.

**Entropy** measures how random the bytes look, from 0 (all one value) to 8 (fully random):

```
H = -sum( p * log2(p) )     p = fraction of the block that is each byte value
```

- Normal code and data sit around 4 to 6.6.
- Compressed or encrypted data sits near 8.
- Packers (such as UPX) compress the real code, so the packed section is near 8.

The app shows 4 KB blocks. Red means 7.2 or above, which usually means packed or encrypted.

Results:
- `WinHelloCPP.exe`: `.text` 6.599, the rest 2.4 to 5.2. Normal.
- `WallaceSrc.exe`: all sections under 5.2. Normal.
- `revtool.exe`: `UPX1` at 8.000, with section names `UPX0` and `UPX1`. This is a UPX-packed binary. The real code is compressed inside `UPX1` and only unpacks at run time.

To check by hand, run the Python inspector in `tools/pe_inspect.py` (run `python3 -I tools/pe_inspect.py <file>`) (read-only, it never runs the file), or use `objdump -h` / `dumpbin /headers` on your own machine.

## Step 5: Pull the readable strings

Strings often reveal messages, file paths, function names and flags. The app's Strings tab extracts ASCII and UTF-16LE runs.

```bash
strings -n 6 sample.exe | head -50
```

`ret2win_params` is unstripped, so `strings` also shows the function names. The Linux 32-bit and 64-bit builds show the same program strings.

## Step 6: Read the instructions (ARM64 and x86)

The app's Hex & ARM64 tab decodes a small set of ARM64 instructions. It does not decode x86, only the prefixes and the first opcode.

For real x86 disassembly and decompilation, use a dedicated tool such as Ghidra (Apache 2.0, free). Open the sample, let it auto-analyze, then look at the `main` function. Start with `ret2win_params`, which has an obvious call to a function named like `win`.

## Step 7: Test by hand

The Hex & ARM64 tab lets you look at a byte and stage a change. Changes only work when the **Modify** switch is on (Permissions tab). With Modify off the app blocks the change and writes a BLOCK line to the Audit Log. That is the guardrail working as designed.

To try it:
1. Import or paste a sample's first 64 bytes.
2. Check the header in Triage.
3. Turn Modify on, tap a byte in Hex, stage a value, then Save edits.
4. Export the patched copy only with Write on.
5. Check the Audit Log: every step should show ALLOW or BLOCK.

## Next steps for learning

- Unpack `revtool.exe` on a copy with `upx -d` (after you install UPX from MacPorts), then rerun the triage. The entropy should drop and new strings should appear.
- Open `ret2win_params` in Ghidra and find the `win` function.
- Run `checksec` on the Linux binaries to see NX, PIE and stack canary settings (the lesson CLAUDE.md lists the expected profiles).
