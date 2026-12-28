# Dot icons

Every icon in the app is drawn from dots that share one size and one spacing. This keeps
icons made at different times looking like one set. The code is
`Control LLM/Screens/Main/DottedIcons.swift`. Add new icons there; don't use SF Symbols
or stroke dash patterns for in-app icons.

## The rules

- **One canvas, two sizes.** Write each icon on a 22×22 point canvas (`DotIcon.canvas`).
  Keep its dots inside 2…20, so a 1pt margin is left once the dot radius is added. Show
  it at 22pt for the chat screen's main controls (circle, gear, paperclip, send, stop) and
  at 18pt everywhere else (copy, every Settings icon, avatar tabs). Sticking to those two
  sizes keeps dot sizes matching across screens.
- **One dot size.** Every dot is `DotIcon.dot` (1.9 on the canvas). Don't give an icon
  its own dot size. If an icon feels too heavy, use fewer dots, not smaller ones.
- **One spacing.** Dots sit about `DotIcon.pitch` (3) apart. `DotPath.line` and
  `DotPath.arc` divide each segment into a whole number of steps close to that pitch.
  Spacing between 2.4 and 3.6 is fine; outside that range, change the geometry.
- **Corners get a dot.** Build outlines from separate line and arc segments, not one
  stroked path, so every corner and endpoint has a dot. Shared corners are merged
  automatically.
- **Use exact points where you can.** Straight lines on whole-number coordinates that
  are multiples of 3 apart (see `copy` and `arrowUp`) give a clean grid. 45° lines in
  steps of (2, 2) do too.
- **Build symmetry, don't eyeball it.** For anything with repeats (gear teeth, rings),
  build one repeat and rotate it, as `gear` does, so every repeat has the same dots. Use
  `ring` with a count that divides evenly by the number of repeats.
- **Rotation is free.** `rotate(_:)` keeps spacing exact, so draw upright and then tilt
  (as `paperclip` does at 40°).
- **Don't line inner details up with the outline.** Details placed on the same 3pt grid
  as a surrounding border read as a dot grid, not a shape. Set them between the
  border's columns (see `page`).
- **Keep it simple.** At 22pt there's room for about 30 dots. A detail that needs more
  won't read. The gear went from 8 teeth to 6 for this reason.
- **Color, not weight, for state.** On the chat screen, icons use the "Question & icons"
  color (`ColorManager.questionColor`), at 40% opacity when disabled. In Settings, icons
  take the color of the label next to them.

## Adding an icon

Add a `static let name: [CGPoint]` to `DotIcons` using `DotPath`, and draw it with
`DotIconView(points: DotIcons.name, color: …)`. Before shipping it, view it enlarged
(a full-resolution simulator screenshot, cropped and scaled up). Check that the spacing
looks even all the way around and that nothing reads as a blob at actual size. When
the shape is in doubt, render two or three versions side by side and pick one.

## Related surfaces

`DitherBand` in `QuestionAnswerView.swift` is the textured background for the
question. It's a 1pt checkerboard on a 2pt pitch in the "Question background" color
(`ColorManager.questionBandColor`) at 12% opacity.
Reuse it for any highlighted row, so highlights and icons share the same dot-matrix
look.
