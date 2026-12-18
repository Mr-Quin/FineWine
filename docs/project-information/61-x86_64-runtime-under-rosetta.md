# 61 — An x86_64 runtime under Rosetta 2

> **Status (2026-12-17).** Builds from scratch with `scripts/build-rosetta-deps.sh` and
> `scripts/build-rosetta-runtime.sh`. Run with Azur Promilia (JP 1.0.2) on an M5 Pro,
> macOS 27.3: launcher, Anti-Cheat Expert, login, play, and DLSS through MetalFX. Experimental:
> not part of `build-finewine.sh`, not in any release, and `scripts/test-finewine-runtime.sh`
> has not been run against it.

## Why

FineWine's runtime is an ARM64 Wine, and x64 programs run in it under FEX. Azur Promilia's
Anti-Cheat Expert stops there before it installs its service:

> The security system does not support the current architecture processor. Please change to an
> x86 architecture device and run the game again. (1-1811-0)

A `+syscall` trace of the ARM64 runtime shows the thread that raises the dialog querying the
processor: `NtQuerySystemInformationEx(SystemSupportedProcessorArchitectures)` seven times,
twice followed by `SystemBasicInformation` and `SystemCpuInformation`, the sequence
`GetNativeSystemInfo` makes. No later processor query precedes `NtRaiseHardError`. On ARM64
Wine answers these with an ARM64 native machine.

That makes a refusal of correctly reported ARM64 hardware likely, but it is not proven. A
check that reads `KUSER_SHARED_DATA`, the PEB or `cpuid` makes no system call and would not
show, and a Wine or FEX fault particular to this game is not ruled out. Running the same game
on Windows 11 on ARM would settle it and has not been done. Reporting x64 from the ARM64
runtime was not tried.

On a Wine that is x86_64 itself, translated as a whole by Rosetta 2, the dialog does not
appear and nothing is misreported to ACE. (Arknights: Endfield also uses ACE and runs on the
ARM64 runtime, so the refusal is this game's, not ACE's everywhere.)

## What it is

The same Wine 12.0-rc1 as the ARM64 runtime, built for x86_64 with a 32-bit side
(`--enable-archs=x86_64,i386`), and the same DXMT. No FEX. The `runtime.json` says
`"architecture": "x86_64"`; the app lists it with the other runtimes and a prefix picks it like
any other. The app sets a prefix's switches only when the runtime's `capabilities` name them,
so the manifest lists the ones this build has: DLSS and its trust switch, GPU identity, the
Metal overlay, full-screen modes, and the display and input switches from `patches/runtime`.

## Patches

`patches/runtime` is applied without `patches/ARM`, and 19 of its patches are skipped. The
list is in `scripts/build-rosetta-runtime.sh`.

- `0002` (run without x18 or low memory) moves the user shared data page to `0x17ffe0000`
  whatever the architecture. An x86_64 Wine with it loops on a fault in its first process,
  reading `%gs:0x30` in `init_options`. Found by bisecting the series.
- The patches that put 32-bit programs in a window above 4 GB (`0043` and its group), and those
  that use its symbols (`0048`, `0102`): an x86_64 Wine runs 32-bit programs below 4 GB as
  Windows does. These were left out by what they change, not by bisecting.
- `0150` needs the `patches/ARM` anti-cheat patches.
- `0058` is applied from `patches/rosetta/replaces/`: one hunk's context comes from a skipped
  patch, and the copy places that line by hand.

`tools/make_requests` is run after patching, since MSync changes the server protocol.

`patches/rosetta` adds three fixes for Rosetta 2, described in
[patches/README.md](../../patches/README.md#rosetta--the-x86_64-runtime-under-rosetta-2):
multi-byte NOPs, 32-bit programs, and GSBASE after a direct system call.

## DXMT

`scripts/build-dxmt.sh` builds for x86_64 when `DXMT_ARCH=x86_64`: its own LLVM 15 for x86_64,
DXMT's `build-win64.txt` cross file, Homebrew's mingw-w64, and separate build folders. The
source, the patches and the signing of `nvngx.dll` are the same as for ARM64.

`patches/dxmt/0008` reads `__wine_wow_window_base` through a weak reference. This Wine does
not export it, so the linker is told the symbol may be missing and the code reads no window.

## DLSS with Azur Promilia

The game uses Unity's NVIDIA plugin (NGX SDK 3.10.4) on Direct3D 11. Four things had to be
true before its DLSS option would turn on, each found from a trace:

1. The runtime's `capabilities` list `dlss`, or the app never sets `DXMT_ENABLE_NVEXT`.
2. The prefix reports an NVIDIA GPU.
3. `nvngx.dll` is registered under `NGXPath` (`patches/dxmt/0006`); stock DXMT writes only
   `FullPath`, which this SDK does not read.
4. `nvngx.dll` carries a signature and the prefix has "Let Streamline load FineWine's DLSS"
   on (`patches/runtime/0099`). The SDK checks the file with `WinVerifyTrust` before loading it.

Then the game crashed on its first evaluation, which has a null depth texture.
`patches/dxmt/0021` refuses that evaluation. After it the Metal overlay shows temporal scaling
from 1510x985 to 2560x1670.

In full-screen the game always presents a swap chain of the screen's size and stretches its
own render into it, so its resolution setting changes the internal render only.

## Not done

- No rule picks this runtime for a game; the user chooses it per prefix.
- No entry in `GameFixes.swift`. The Yostar launcher needs `--disable-gpu` to show its window,
  set by hand in the program's arguments for now.
- Wine Mono is not bundled, so a new prefix is offered the download.
- Cmd+Q, copy and paste, and the game restarting itself after an update are unchecked.
- Whether the null depth texture is only the game's first evaluation was not measured.
