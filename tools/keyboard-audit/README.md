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
