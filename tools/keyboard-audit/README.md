# Keyboard pixel audit

Tools that compare Glyf's keys with Apple's keyboard, pixel for pixel, from simulator screenshots (`xcrun simctl io <udid> screenshot`).

- `keyaudit.swift shot.png 1700`: every key's box, corner fit and ink box.
- `keydiff.swift apple.png apple.txt glyf.png glyf.txt 0`: per key, how many pixels differ at all. The target is 0.
- `diffimg.swift`: Apple | Glyf | difference, side by side.
- `corners.swift`: checks that every key corner is the same (mirrored) and prints one.
- `iconcrop.swift`: cuts a function key's icon pixels into GlyfKeyboard/AppleKeys.
- `probe.swift`: raw pixel values along a line.

## The fits

They run on the simulator with iOS's own renderer:

- `RunnerTests/KeyLetterFitTests`: the letter face, size and pixel origin (GLYF_FIT_SHOT / GLYF_FIT_BOXES).
- `KeyCornerFitTests`, `KeyIconFitTests`: the corner and icon fits.

## iOS 27.2 at 402pt (2026-12-13)

- **Letters:** lowercase is SF Compact LightG3 at 25pt; capitals are SF Compact Regular at 23pt. The baseline sits 84px below the key top. Per-letter origins are in KeyLetterFace.appleOriginX.
- **Key edges:** snapped to pixels.
- **Shift and delete:** 45.5pt wide.
- **Corners and icons:** Apple's own pixels (AppleKeyCorner, AppleKeyIcon).
- **Result:** every key on the letter board is 0 px different in light mode, lowercase and capitals. The exceptions are Glyf's bound-key dots and the space bar label.
- **Rows:** they sit 12px (4pt) above Apple's, because iOS ends a third-party keyboard there.
- **Caveats:**
  - Compile with swiftc.
  - Take Apple's reference from its English (US) keyboard in the same field and shift state.
  - A reinstall flips the simulator back to Apple's keyboard.

## Every iPhone size, unattended (2026-12-13)

`./build.sh` compiles the Swift tools into `bin/` (git-ignored). Then, one simulator at a time:

- `simsetup.sh <udid>`: boots it with Apple's English (US) keyboard, Emoji and Glyf, installs the app, opens Messages.
- `capture.sh <udid> <dir> [apple|glyf]`: runs `GlyfM0UITests/KeyboardAuditUITests` (build-for-testing, install, kill the stale keyboard process, test) and screenshots both boards in five states, light and dark. The test asks for each appearance through `dir/.want-<look>` and the script answers with `simctl ui appearance`; XCUIDevice can't switch it, and xcodebuild resets it.
- `fitall.sh <udid> <dir>`: fits every letter and symbol on Apple's captures.
- `mkboard.sh <dir>`: writes the size's position tables (`dir/tables.swift`, pasted into `KeyLetterFace.boards`) and cuts its icons, which are size-tagged, into `GlyfKeyboard/AppleKeys`.
- `audit.sh <dir>`: compares Apple's key boxes with Glyf's and reports per-key pixel differences for every state.

### What changes per size

Each size is an `AppleBoard`, picked by letter key width:

| Phone | Width | Keys | Side keys | Rows |
|---|---|---|---|---|
| 17e | 390pt | 96-97 x 129px | 43.83pt | 4pt high (iOS limit) |
| 17, 18 Pro | 402pt | 100-101 x 129px | 45.5pt | 4pt high (iOS limit) |
| Air | 420pt | 105-106 x 135px | 47.83pt | exact (7pt lift) |
| 18 Pro Max | 440pt | 111-112 x 135px | 50.17pt | exact (7pt lift) |
| Duo closed (outer screen) | 466pt | 119-120 x 135px | 53.83pt | exact (7pt lift) |
| Duo opened (inner screen) | 800.67pt window | 207-208 x 116-117px, 79.11pt pitch | 92.67pt | exact (3.89pt lift, own pitch) |

- **Faces:** the same on every size. Lowercase is 25pt, capitals 23pt. Symbols use the capitals' face, the same with the `case` feature, or the lowercase face at 27pt. Only the whole-pixel origins move, and 135px keys put the baseline 3px lower.
- **Dark keys:** white at 41/255 over iOS's translucent sheet (#464646 over #222223, #444444 over #202020), so the dark face, corners and icons are drawn as white coverage. Corner ties go to the conversation sheet.
- **The Duo:**
  - iOS hosts its keyboard in a 452pt window on a 466pt screen, so the keys reach past it (`KeyMetrics.screenBleed`). The outer half point of the edge keys is lost.
  - Its board is resampled, so letters and symbols are Apple's own pixels (`glyph-<hex>` overlays), with corners of its own.
  - Its bottom row is 123 · globe · emoji · space · mic · return.
- **Duo opened:** iOS centres an 800.67pt window. Apple's board in it has its own gap, pitch and rows, a 12pt corner radius, and a globe row of 64 / 64 / 63.67 / space / 63.67 / 101pt. Its keys sit on sub-pixel positions, so corners stay within 8 levels, never one table.
- **Duo screenshots:** pass `--display=1` (closed) or `--display=3` (open) to `simctl io screenshot` (`CAPD_DISPLAY`). Switch posture with the simulator MCP.
- **Duo taps:** XCUITest element taps double-fire there; tap with the MCP instead.
