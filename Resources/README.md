# Application icon

The app and sidebar share `FloraMail.icns`. The supplied originals are
in [Icons](Icons/). The 16, 32, 256 and 512 pixel PNGs are used directly.
The remaining 64, 128 and 1024 pixel representations are rendered from
`flora-mail.svg` in sRGB. The icon set is packaged with macOS `iconutil`
at 16, 32, 128, 256 and 512 points, each at 1x and 2x.

Bundled ICNS SHA-256:
`5b6e9342480d236d4a354e6a2cdbbd359b6b2cacc888f33407eac5ea5b9df892`

The original teal icon from `Flora-Mail-macOS-Icons.zip` is preserved in
Git at `6189fdb:Resources/FloraMail.icns`.

`Scripts/Info.plist` declares `CFBundleIconFile`. Both Debug and Release runs of
`Scripts/build-app.sh` copy the declared resource into the application's
`Contents/Resources` directory before signing. `Scripts/package-release.sh`
includes that complete application in the release archive.

This resource belongs to the application bundle packaging workflow, rather than
a separate SwiftPM resource bundle or asset catalog. Use the packaged `.app`
to see the application icon; a bare `swift run FloraMail` is not an app bundle.
