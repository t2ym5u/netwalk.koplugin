# Changelog

All notable changes to this project will be documented in this file.

## [1.4.1] - 2026-12-09

### Changed
- Picks up game-common 1.26.0: countdowns and timers measure fractions of a
  second (a round ends on time), and in the board zoom several short drags
  add up.

## [1.4.0] - 2026-12-09

### Added
- "Zoom in on the board" in the menu when the grid's cells are under 7 mm,
  which happens with the largest grids in landscape (11×11: 6.4 mm, 6.0 mm on
  hexagons): a part of the board drawn bigger (cells about 9 mm), moved by
  dragging (game-common's `board_zoom.lua`). Smaller grids, and the board with
  the zoom off, draw exactly as before. Hint moves the view onto its tile.

### Changed
- Picks up game-common 1.25.0: board zoom with clue bands on every side,
  board refreshes through the screen.


## [1.3.0] - 2026-12-09

### Added
- Records (menu → Records): puzzles solved, best time per size and level,
  and the streak of days with a puzzle solved. A puzzle solved with a hint
  or with the solution shown does not count. A Daily Challenge solved is
  reported to the Dashboard, which marks it done on the solve rather than on
  launch.

### Changed
- Picks up game-common 1.24.0: the shared Display setting (larger text,
  thicker grid lines, landscape controls on the left), Records and Daily
  Challenge solves, board zoom where cells are small.


## [1.2.2] - 2026-12-09

### Fixed
- The undo history saved with the game is bounded to the last 200 moves, like
  the rest of the collection's: it no longer grows the settings file (and
  every save) without limit over a long game. A game saved by an older
  version loads with its 200 most recent moves.

### Changed
- Picks up game-common 1.23.0: timers and play time stop while the reader
  sleeps, and a saved game that can no longer be read offers to start a new
  one instead of keeping the game from opening.


## [1.2.1] - 2026-12-09

### Changed
- Picks up game-common 1.22.1: the category table knows the games released
  on 2026-11-30. No change to this game.

## [1.2.0] - 2026-11-30

### Added
- Board menu: hexagonal tiles (six sides, a tap turns them a sixth of a
  turn) and connected edges (a pipe may leave one side of the board and
  come back on the opposite one; dashed frame). Both keep unique puzzles
  solved by reasoning alone and the three levels (local rules, loops, ways
  out). Best times are kept per board.
- Daily Challenge: the board of the day is the same for everyone, one of
  the menu's boards after the other from day to day (size and difficulty
  stay yours); on a day that falls on the classic board, the grid is the
  one it always was.
- Needs game-common 1.22.0 (grid_topology, hex_grid, hex_widget_base,
  DailySeed.pick).

### Changed
- The solver works for 4 or 6 directions on any grid. The classic board
  is dealt exactly as before (checked on 72 boards), so the Daily
  Challenge is unchanged.

## [1.1.7] - 2026-11-24

### Changed
- Picks up game-common 1.20.0: a deferred action no longer runs once the
  game is closed or a new game has started, and the game is saved a few
  seconds after a move instead of after every one, and at once on close,
  suspend or power-off.

## [1.1.6] - 2026-11-24

### Changed
- Picks up game-common 1.19.0: with the Dashboard installed, the title bar's
  close icon becomes a house that goes back to it.

## [1.1.5] - 2026-11-24

### Changed
- Picks up game-common 1.18.0: a status line cut off with "…" opens in full
  when tapped, so a long hint can be read.

## [1.1.4] - 2026-11-18

### Changed
- Picks up game-common 1.17.0 (a board redraw fix used by chess, binairo and
  tatami; no change in this game).

## [1.1.3] - 2026-11-12

### Changed
- Picks up game-common 1.16.0: games for two readers (new Two readers
  category) and the shared Start / Join dialog.

## [1.1.2] - 2026-11-04

### Fixed
- A game no longer crashes when an outdated plugin is installed alongside:
  shared modules left behind by an older plugin are replaced by this
  plugin's own copy instead of being used as they are.

## [1.1.1] - 2026-11-04

### Changed
- Uses less memory: the game loads when you open it, not when KOReader
  starts, so it no longer takes memory or startup time while unplayed.

## [1.1.0] - 2026-11-04

### Changed
- Faster puzzle generation, same puzzles: each candidate network is rated
  one reasoning level after the other instead of from scratch, and the
  local-rule pass is quicker. Hard went from up to 55-75 ms on a desktop
  (about 2 s on a Kobo) to roughly a third of that.
- A progress bar appears if Hard takes more than a moment to generate.

## [1.0.3] - 2026-11-03

### Changed
- Picks up game-common 1.11.0: the shared on-screen keyboard (where used)
  gives every key the same letter size, and the no-repeat history helper.

## [1.0.2] - 2026-11-02

### Changed
- Picks up game-common 1.10.0: the shared Tools → Games menu also lists
  the games' new "· multiplayer" entries under Party & quiz.

## [1.0.1] - 2026-11-02

### Changed
- Listed under **Tools → Games**, grouped by category, instead of its own
  entry in the Tools menu (game-common 1.9.1).

## [1.0.0] - 2026-10-30

### Added
- First release: Net (NetWalk) on 5×5 to 11×11 grids, without wrapping.
- Generator grows a random spanning tree from the central source and keeps
  only puzzles its deductive solver cracks at the chosen difficulty, which
  also proves the solution unique.
- Tap to turn a tile (clockwise or counter-clockwise, set in the menu),
  long-press to lock it. Powered pipes drawn solid, unpowered ones hollow.
- Hint, Undo, Restart, Show solution, move counter, timer, best time,
  auto-save. French translation.
