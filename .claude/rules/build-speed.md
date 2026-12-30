# A slow build

Read the build's record before you measure or change anything. `vblank build`, `vblank run` and
`ruby game.rb` leave `build/.build-stats-<console>.txt` beside the game file, and the build before it
in `.build-stats-<console>.previous.txt`. `Messages::BuildStats` writes it.

```bash
vblank build game.rb                              # build/.build-stats-<console>.txt beside the game
VBLANK_BUILD_STATS=off vblank build game.rb       # none
VBLANK_BUILD_STATS=one.txt vblank build game.rb   # one-gba.txt, one-gbc.txt: one file a console
VBLANK_BUILD_STATS=on vblank build game.rb        # as where it is not set
```

With `--output` or `--format=ir` and no build folder, none is written, since the record makes no
build folder for them. A library call writes one only where a path is given. A test run has `off`
(`vblank/testing`), so give a path to read a test's build.

| part | what it tells |
|---|---|
| `reading N` | the CPU time of one reading of the game and why it was read again; in a build that has run a while, the most memory held up to then, as on the last line. `from the kept reading` is a game that did not change |
| `known seed`, `data pack cache`, `data pack unpacking` | whether each shortcut was used, and why not |
| `step <name>` | wall time and CPU time with the child processes waited for. `Building once to measure` holds a whole build: the steps above it are part of its time |
| `stored answers` | for each answer kept on a program's nodes: asked, worked out, worked out again for the same node, worked out on a program not finished, and dropped, with the line of VBlank that dropped it |
| `places that keep whole numbers and fractions both` | a line of the game for each place given both. Each costs a byte beside the number and code for both kinds. Every number written with a decimal point, the first one too, drops it |
| `now: <name>`, no `end of build` | the build stopped in that reading or step. A stopped build has no `stored answers` |

Faults to look for: an answer worked out about as often as it is asked, or dropped again and again; a
large `on a program not finished`, which is an answer kept by no one; and many readings that each find
one or two things.

Then read `docs/plain-ruby-compiler/where-it-sits-and-build-speed.md` (what has been tried and set aside)
and `docs/plain-ruby-compiler/watching-setup.md`.
