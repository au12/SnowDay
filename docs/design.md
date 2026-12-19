# Design

## The home screen

Three concepts were rendered at Apple TV size before any interface was built:

- **A · Channel guide.** Each console a TV channel, games in a guide grid.
- **B · Game shelf.** Box spines on a shelf.
- **C · Boot screen.** Near-black, one row of consoles, pixel-type headings, one accent colour per console.

Adam chose **C, with A's channel flicker** and more playful touches. C puts focus on Resume, so the last game is
two presses from the Apple TV's home screen; it has the largest type and the least on screen.

## Rules

- **Plain words.** Quit says Quit. The theme lives in the look, never in a label.
- **Flat.** No Liquid Glass, no glassy or 3D chrome. No control uses a system button style; every one goes through
  `FlatButtonStyle` or a sibling, where focus is a solid fill in the console's colour.
- **Pixel type for headings only** (Press Start 2P). Everything you read at length is the system face at couch size.
- **One accent per console**, all readable on near-black.
- **Fun that doesn't slow anyone down:** slow pixel snow behind the home screen, tiles that hop when focused, a
  burst of TV snow and a green channel number when you change console, a loading bar made of blocks.

## The name and the mark

"Snow" is what an untuned television shows, and a snow day is a day at home with the games. The mark is a pixel
snowflake with a pink drop shadow; the dots around it are TV snow in the eight console colours.
`scripts/make-brand.py` draws the icon, the Top Shelf banners and `docs/brand/`.
