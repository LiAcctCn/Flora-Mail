# Flora Mail v0.3.0 — Preview

Flora Mail now adapts to narrow windows and keeps the same message actions within reach as you switch between the inbox and reader.

## What's new

- The sidebar folds away in compact windows. Today, the reader and the composer adapt their layout as you resize the window.
- The message list, reader and compact toolbar now group commands in the same order. Reply and compose controls match the top toolbar in size.
- Native Liquid Glass appears on macOS 26 and later. The build now records the correct SDK version so macOS can display the new controls. Earlier systems use standard controls and materials.
- The app and sidebar share a new green envelope and leaf icon.

## Installation

Requires **Apple Silicon and macOS 14 or later**. Open **Flora-Mail-Beta.dmg**, drag **Flora Mail.app** to **Applications** and eject the disk image. The ZIP contains the same app, a first-use guide and the build revision. Each download has a matching SHA-256 file.

The app is signed locally with an ad hoc signature. It lacks Developer ID signing and Apple notarization, so macOS may block the download from opening. Keep system security enabled. See the [release guide](https://github.com/LiAcctCn/Flora-Mail/blob/v0.3.0/Docs/ReleaseGuide.md) for setup and limitations.

## Verification

All 422 automated tests passed on Apple Silicon with macOS 27.2, including WebKit isolation and local OAuth and SMTP checks. Manual checks used Demo Mode with fictional mail. Live Gmail, Microsoft and iCloud accounts and the macOS 14 runtime remain unverified.
