# Full-screen player: the control rows' geometry

Two alignment defects were reported on 2026-12-09, both fixed in
`lib/modules/player/`:

1. the second row's icons did not sit under the transport row's icons
   (download↔shuffle, timer↔previous, heart↔play, add-to-playlist↔next,
   share↔repeat);
2. the third row's **Queue** glyph sat closer to the left edge than the **Lyrics**
   glyph did to the right edge.

This file records the geometry and, more importantly, why the obvious fixes do not
work, so the next change does not undo them.

---

## 1. Why the two icon rows drifted

Both rows were `Row(mainAxisAlignment: spaceEvenly)` over children of **different
widths** — the primary play button is wider than the skip icons, and the download
control is a fixed `kPlayerDownloadButtonSize` (38) while its neighbours take their
width from `ButtonSize`.

`spaceEvenly` distributes the **free space**, not the **centres**. With unequal
child widths the centres of each row land on different fractions of the width, so
the two rows cannot agree except for the first child — which is exactly what was
seen: download *was* under shuffle, and everything after it was not.

### The fix: one grid, [PlayerSlotRow]

```
Row(children: [for (child in children) Expanded(child: Center(child: child))])
```

Every child gets an equal slot, so its centre is `width * (i + 0.5) / count` no
matter how wide the child is. Two rows with the same count therefore share centres
**by construction**, and the alignment cannot drift again when a glyph, a button size
or the theme changes.

* the full player turns it on for both rows (`alignSlots: true`);
* it defaults to **off**, so the compact bottom player (`bottom_player.dart`) and
  the desktop mini-lyrics player keep exactly the geometry they had.

An unavailable action keeps its **empty slot** (`SizedBox.shrink()`), so a
downloaded/offline track — which has no like control — does not shift the four
icons around it.

`test/player_alignment_test.dart` pins all of this, including a row with widths
`[38, 44, 64, 44, 30]` (i.e. not equal by luck) and two rows with *different*
widths sharing centres.

---

## 2. Why the Queue glyph was nearer the edge, and why "centring it" cannot fix it

Every labelled action is `[glyph][label]` — the glyph is the **leading** element.
Inside a slot, that puts the **left** item's glyph at the slot's start (close to the
screen edge), while the **right** item's glyph sits one *label width* inward from the
slot's end.

Doing the arithmetic for a 720 px screen and three equal slots (240 px each):

| Layout | Queue glyph from the left | Lyrics glyph from the right |
|---|---|---|
| both left-aligned (what shipped) | ≈ 30 px | ≈ 170 px |
| both **centred** in their slot | 100 − g₀/2 ≈ 65 px | (720/6) + g₂/2 − 22 ≈ 113 px |

where `g` is the item's own width. Centring does not help: it shifts both glyphs by
*their own* half-width, and the two items have different widths ("Queue" vs
"Lyrics"). **No arrangement of "glyph then label" can equalise the two glyphs**,
because the label always separates the right-hand glyph from its edge by its own
width — and that width changes with the locale.

### The fix: make the row mirror-symmetric

Queue keeps its glyph on the **outside** (left) and Lyrics puts its glyph on the
**outside** (right) with `iconAfterLabel: true`. Both glyphs are then pinned to the
row's own edges, so their insets are equal **in every language**, and the middle
action stays exactly centred in the third slot.

The test suite asserts the equality, and also asserts the counter-example (two
leading glyphs are *not* equidistant), so if someone later "simplifies" the row back
to two leading glyphs the suite says why that was rejected.

---

## What was NOT changed

* the transport controls themselves, their order, their sizes and their behaviour;
* the action set of either row (item 15's order is untouched);
* the bottom player and the mini-lyrics player (the grid is opt-in);
* an admin-uploaded wallpaper action, when one ever exists, keeps its own space
  **after** the five slots rather than squeezing into a sixth: it has no transport
  counterpart to align with, and a sixth column would misalign the five that do.
  (No track has wallpapers today.)
