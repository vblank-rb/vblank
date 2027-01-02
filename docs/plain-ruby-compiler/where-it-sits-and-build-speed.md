# Where it sits, and how fast it builds

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

**When a build is slow, start here.** "Why a build reads a game more than once" says which readings are
needed, and "Tried and set aside" what was measured and dropped. What a `TracePoint` costs a build, why
each one is there and what could take its place is in [Watching setup](watching-setup.md).

The compiler is a directory with one front door:

```
lib/vblank/ruby_compiler.rb      the front door: RubyCompiler.game_block(block, settings)
lib/vblank/ruby_compiler/        Walk, Places, Kinds, Constants, CoreEffects, Sites, NodeTable ...
```

This page is the design the compiler is built to. Where the source rewrite it replaced (removed from the tree) did something else, the page says so.

## The setting

There is none. The compiler is the only front end, and `plain_ruby:` was removed with the source
rewrite it chose between: a game that names it gets an `ArgumentError`. `VBlank.build` asks for the
game's block through `VBlank.game_block` and gets back a block that records the game on a builder;
`RubyCompiler.game_block` makes it, and `Cartridge::EvaluatedGame`, the checks and every lowering
read what it records.

## Where it sits

`lib/vblank/ruby_compiler/`, module `VBlank::RubyCompiler`, with its front door
`ruby_compiler.rb`. It is a module of its own, not more files in `dsl/`, because what it is (a
compiler from Ruby to the IR) is not a thing a game names. Its interface is one method, `RubyCompiler.game_block(block, settings)`; everything else is inside: the walk (`Walk`), the fixed point over
written places (`Places`), the kinds (`Kinds`), the constant rule (`Constants`), the effects table
(`CoreEffects`), making sites and rooms (`Sites`), the node table (`NodeTable`), the prelude, the
refusal and the cost warnings. It emits through the builder's own verbs and containers, and adds
the `stop` and `log` kinds to the IR.

## How fast it builds

The compiler stays in Ruby, as the framework is, and Prism, which is in C, is a small part of a build.
How large the rest of the compiler's work is depends on how a game is written. When the compiler was
built, on the largest examples, its share was small and the console's lowering was most of the build. A
game written as ordinary methods is another matter: a computer player, or a board of sprites picked by
number. It is read several times ([why](#why-a-build-reads-a-game-more-than-once)), each reading runs
setup again and walks the per-frame code, and the reading is most of its build.

When a build is slow, find out which part it is before you change anything:

- Read `build/.build-stats-<console>.txt` beside the game. `vblank build`, `vblank run` and
  `ruby game.rb` write it as they go, and keep the one before as `.previous.txt`;
  `VBLANK_BUILD_STATS=<path>` has any build write it there, with the console before the ending, and
  `VBLANK_BUILD_STATS=off` writes none. It is plain lines: the versions, each reading's CPU time and
  why the game was read again, each shortcut and whether it was used, each step's time, the memory
  held by then in a build that has run a while, how often each stored answer about the program was
  worked out, and the lines of the game that make a place keep whole numbers and fractions both. It
  holds counts, causes and at most a game file's name and a line, so it can be sent on.
- `VBLANK_LOG=info vblank build game.rb` gives the same readings and phases as the build goes, with the
  game's names in the reasons.
- `/usr/bin/time -l ruby -I lib bin/vblank build game.rb --console gba` (macOS) gives the instructions
  the processor ran and the most memory the build held. Compare two builds by these, not by seconds: a
  busy machine changes the seconds and hardly changes the instructions.
- Then profile, for time and for memory.

Two things keep the cost from coming back unseen. `TestReadingCounts` holds the readings and bodies of
small games exactly (a body is one list of lines the compiler walked). `rake games:check` builds
`games/checkers` and compares its cost with `games/record.json`.

### Figures

The figures of this section and of the next two are from a compiler that tried each read past an
Array's end as nil once the build had settled. It no longer does ("Tried and set aside", below).

Fresh builds, from nothing, on an Apple computer with Ruby 4.1.0 and `VBLANK_PARALLEL=0`.
"Before" is commit feeb5e1692, where this work began. "Now" is main at 5a77684deb. Instructions are in
thousands of millions, memory (maximum resident set size) in MB.

| game, console | instructions before, now | memory before, now | readings before, now | bodies before, now |
|---|---|---|---|---|
| a board game, Advance | 1,584, 735 | 3,623, 620 | 8, 6 | 296,507, 107,597 |
| a board game, Super Nintendo | 1,272, 597 | 2,754, 466 | 8, 6 | 275,829, 92,827 |
| a board game, Genesis | 1,275, 552 | 3,716, 492 | 8, 6 | 278,783, 94,937 |
| a board game, PlayStation | 1,687, 822 | 3,311, 808 | 8, 6 | 320,139, 124,477 |
| `games/checkers`, Advance | 694, 601 | 645, 470 | 9, 10 | 47,286, 53,908 |
| `games/checkers`, Super Nintendo | 428, 405 | 323, 309 | 9, 10 | 32,526, 36,688 |
| `games/checkers`, Genesis | 426, 397 | 337, 300 | 9, 10 | 32,526, 36,688 |
| `games/checkers`, PlayStation | 629, 581 | 471, 423 | 9, 10 | 47,286, 53,908 |
| another game, Advance | did not build, 501 | did not build, 354 | did not build, 8 | did not build, 373,913 |

`games/checkers` is read once more than before. The added reading lets 9 reads past an Array's end give
nil, as Ruby does, where the older build stopped the game at them. The board game does not build for
DOS: it wants 773 KB below the first megabyte, where 600 KB is free.

The build that `vblank run` makes, for the Advance, as a first build, again with nothing changed, and
again with one number changed:

| game | instructions: first, unchanged, changed | readings |
|---|---|---|
| `games/checkers`, before | 545, 544, 542 | 9, 9, 9 |
| `games/checkers`, now | 492, 131, 475 | 10, 1, 10 |
| another game, now | 430, 113, 431 | 8, 1, 8 |

### The JIT

A build turns YJIT on. On the same fresh Advance builds, in instructions:

| | a board game | `games/checkers` |
|---|---|---|
| YJIT, as a build runs | 735 | 601 |
| no JIT | 1,235 | 868 |
| ZJIT | 1,007 | 791 |

A trace set to watch setup can keep YJIT from compiling much of what runs after it.
[Watching setup](watching-setup.md) tells how that cost was cut.

## Why a build reads a game more than once

The compiler builds the code with what it knows, and a later line can show that wrong: a name it took as
fixed is one the game changes. Then it reads the game again, knowing more. Each reason to read again,
and what was done about it:

| why the game is read again | answer |
|---|---|
| A line changes a name, a field or an Array that the reading took as fixed | Needed: the code was built as if it never changes. |
| A place is found to hold one of several objects, or a class to need a room for objects made in play | Needed, for the same reason. |
| A class needs a room, and its objects hold objects of other classes, which then need rooms too | Found ahead, in place of a reading for each class of the chain: the next reading gives each of them a room, from the objects setup made (`EarlyRooms`). Where the settled build does not bear such a room out, or a reading with one stops, the game is read again without them. |
| A number is proved to stay below a size | Needed for the smaller code: the proof takes tests out of it. |
| A line tests for nil a read past an Array's end, which the reading built to stop the game | Needed: the next reading builds the read to give nil. |
| That nil reaches more places | Needed, until a reading finds nothing new. |
| A game asks a sprite for nil | Needed: the test is played on the settled game, in at most three readings. |
| A `once` must be made as the game plays, an object changes after it is made, or a line of setup must be watched | Needed: the reading before built it the other way. |
| The game is unchanged since its last build | Skipped, by the kept reading (`KnownSeed`): one reading, checked against what was kept. |
| A mistake that no later reading can lift, such as an option that does not exist | Ends early, at the reading that met it. |
| A reading would start with all that an earlier one started with | Ends early: the build stops with its refusal. |

Each reading of the three games' fresh Advance builds (main at 5a77684deb). None of them is skipped or
ends early:

| reading | a board game | `games/checkers` | another game |
|---|---|---|---|
| 1 | Needed: nothing is known yet. | Needed: nothing is known yet. | Needed: nothing is known yet. |
| 2 | Needed: fields and Arrays change, and a class needs a room. | Needed: fields and Arrays change. | Needed: fields, Arrays and their lengths change. |
| 3 | Needed: places hold one of several objects; numbers proved small. | Needed: a name and more fields change; a room. | Needed: two more fields; kinds of number in Arrays. |
| 4 | Needed: 9 more numbers proved small. It settles. | Needed: two more fields; a second room. | Needed: one more kind of number. It settles. |
| 5 | Needed: 126 reads past an end are tried as nil. | Needed: room sizes, and numbers proved small. It settles. | Needed: 71 reads are tried as nil. |
| 6 | Needed: the nil reaches 2 places. Kept. | Needed: 11 reads are tried as nil. | Needed: the nil reaches 58 places. |
| 7 | | Needed: the nil reaches 4 places. | Needed: a line refuses the nil of 4 reads. |
| 8 | | Needed: it reaches 4 more. | Needed: those 58 places, learnt again. Kept. |
| 9 | | Needed: a line refuses the nil of 2 reads. | |
| 10 | | Needed: 2 places, learnt again. Kept. | |

## Measured and not built yet

### Give a later call the walk an earlier one made

A large game calls the same method on the same object with the same arguments many times a reading, and each
call is walked. Each repeated walk was compared with the first, in an instrument that reused nothing. Leaving
out every identical repeat would save at most about 13% of one large game's build and 2% of another's, less
about 2% to record what each walk reads. Only walks that build no statement would save about 7% and 2%.

A repeat with the same key, which read the same facts, often came out otherwise: 20,967 times in one reading
of the first game. So a reuse must hold to these, or walk the call again:

- **What the walk answers from is in the key.** Today it also rests on state that no read shows, such as a
  pool's writes and a fade's colours. Each must become a read.
- **Every note is replayed.** Every walk notes something, and a note not made builds a wrong game with no
  message. Some notes only a repeat makes (a handle handed on one side of a test, a loop not proven), and
  some name the routine where the first walk's named none.
- **Statements are made again where they differ.** A `once` adds statements on a repeat, a name or an object
  can be the walk's own (`walk1_ahead`, `walk2_ahead`), a node can change after it is noted, and the same
  statements can name other variables.
- **It is checked by the cartridge.** A reuse is right only where it gives the same bytes with it off and on.

The cartridge gains nothing, since the same bodies are one routine already. An earlier trial that walked a
method once for all its callers lost what each caller knew, and built wrong games with no message.

## Tried and set aside

Read this before you try one again. Each was built and measured before it was dropped, but for a row that
says it was not built.

| what | why it was set aside |
|---|---|
| Run every large loop of a known count as a loop the game runs, in place of writing it out | A number the build had known was then worked out by the console, in 32 bits and small fractions, so some games played wrong with no message. Where the work depends on the round's number, a pass cost 2 to 49 times as much. |
| Do that only where a round records the same code as the one before it | Right and no slower, and too small a gain. On a small board game it cut the build's instructions by 14% on the Advance and by nothing on the Super Nintendo or the Genesis, where the loop it could reach has one and two rounds. |
| Try a read past an end as nil from the first reading that meets it, before the build settles | A later reading could prove the read inside its Array, and its "may be nil" stayed. Giving a refused try up cost more readings than the tries saved. On the Advance a small board game took 15 readings and 818 billion instructions, against 10 and 662 with each read tried once the build has settled, and another game 11 and 657 against 8 and 514. Told from the start which reads must stop, the board game would take 6 and 463. Small games that read past an end usually pay one or two readings for this. Of the larger games measured, one went from 5 readings to 6 and one from 3 to 5, each with the same cartridge. |
| On a refused early try, go back only to before the first one and keep what was learnt since | It made another cartridge for the board game, and took 18 readings and 1,026 billion instructions. |
| Read again only what a new fact touched, from a graph of what each part of the walk read: a worklist fixed point ([data-flow analysis](https://en.wikipedia.org/wiki/Data-flow_analysis), Kildall's method), kept as incremental compilers keep it ([Salsa](https://salsa-rs.github.io/salsa/), [rustc's red-green marking](https://rustc-dev-guide.rust-lang.org/queries/incremental-compilation.html)) | Built and measured on six games. It helped one: a small board game on the Advance went from 1,050 billion instructions to 850, where trying reads as nil early, without a graph, gave 742. Four large games built in the same instructions as before, within one in a hundred. Its proofs that a read stays inside its Array also stopped games that Ruby plays on. Places written, handed to the second reading, is the one fact it could still give: at best one game would go from 4 readings to 2. |
| Settle, inside one reading, every place where a whole number meets a fraction, in place of one step of it a reading | Not built. A large game's second reading was started with all 98 such facts already known, and the build took 6 readings either way: the same readings also learn which loop counts need a test, and which routines setup calls. |
| Try each read past an Array's end as nil once the build has settled, so that a game that reads past an end plays on as Ruby does | The compiler did this. On three larger games, a build without it took 18% and 42% fewer instructions for the Advance and 22% fewer for the Color, and none of them changed a line. So a read past an end now stops the game unless the game handles its nil, and the message names the line and how to fix it. Some forms that Ruby plays on now stop: a comparison, a `case` with no `when nil`, `include?`. |
| Go on reading after a class is found to need a room, in place of stopping there | It saved one reading at most. |
| Follow "may be nil" along the writes a reading recorded, in place of one step of it a reading | Not built. It saves one reading of the board game's ten, and it can mark a place the walk would not, which changes cartridges. |
| After a read is stopped, drop only the facts that came from it, in place of all of them | Not built. One reading at most, and a fact kept after it stops holding is the fault that sank the early tries. |
| Stop a read at the first reading that refuses it, without waiting for one that finds nothing new | Not built. One reading, and it can stop reads that a settled build would not. |
| Run a `once` with no watch until the build settles, then read the game one more time with the watch on, and start again where that finds a `once` that must be made as the game plays | It cut a small board game's fresh build with one `once` by a third, and it was wrong twice. A `once` that ran unwatched could print, change a part or stop the build before the watch found it, and one source could give two cartridges, by what an earlier build had kept. Setting the watch on the methods that the `once` can call takes away more of the cost, and the `once` never runs unwatched: where the list of those methods rests on a guess that can be wrong, the watch goes on everything ([Watching setup](watching-setup.md) names the guesses). |
| Keep the program's nodes by kind, and its routines by name, until a write | It saved 1.6% of the board game's build on the Advance, with the same bytes, and 5% was asked of it. It saved 3.3% with writes to lists unwatched, which is not safe. Most of a walk's cost is the work done at each node, which an index keeps. |
| Start an edited game from the places its last build found, each named by its file and line | `vblank run` did, and stopped; `vblank build` never did. A place can hold itself up after the edit has taken its reason away, and checking that a reading writes every place it was given does not see it. In each of 12 small games written to try it, a mistake the author had mended went on being said in every later build. In one, a field that held a Symbol before the edit was still kept as one, and the game stopped where a build from nothing plays. Two places that hand nil round between themselves also gave another cartridge from the same source. Building from nothing costs up to 38% more work for a small edit in `vblank run`. On a small board game, a changed number took 394.7 billion instructions and 6 readings, and takes 499.6 and 10 from nothing. On another game, it took 323.0 and 5, and takes 443.6 and 8. A line added above the rest took that game 322.7 and 5, and takes 444.2 and 8. The board game lost the places after such a line, so there it took 532.5 and 11, and takes 498.6 and 10. It was chosen all the same, since a build is to give what its source says: an author who mends a mistake must not go on being told of it, or have the game stop, or get another game than a build from nothing gives. An unchanged game still starts from all its last build found, in one reading. |
| Keep the answers to the nil questions too, the reads that stop the game among them, where the method each came from and all it calls are unchanged | Not built. Each of the two games would have built in one reading, saving 9 and 7, but it can play wrong. A read stops the game because a method elsewhere refuses its nil, and the edit takes that line out: the kept stop stays, and the game stops where a build from nothing gives nil. The method that refused reads the value, and the method the read is in does not call it, so a rule about what a method calls misses it. A sound rule needs a record of where each value goes, which the compiler does not keep. The answers kept without the stops are refused by the first reading, which costs one reading more than a build from nothing. |
| Have `vblank run` start an edited game from the places it plays, each named by the path to its node, so that an edit above it does not lose it | Built and reviewed twice, with what kind of thing each place holds kept too, then tried a third time without the kinds. With them, a mistake the author had mended went on being said, or went on stopping the game. Without them it saved 3 readings of a small board game's 10, but only 7% of its instructions, since the first readings are the short ones; another game saved 1 of 8, and 2%. One of the board game's 3 needs only the places; the other 2 need the classes known to need a room as well. And a place alone can go stale. In `if on`, `on = false`, `x = nil`, `end`, the edit takes out the only other line that sets `on`. A build from nothing takes `on` for false and never reads the block. A build that starts with `on` known reads it, finds `on` written there, and so keeps it, and goes on saying that `x` may be nil in every later build. To catch it, a build would have to show that each kept place can be reached from nothing, as [conditional constant propagation](https://dl.acm.org/doi/10.1145/103135.103136) does. |
| After a line refuses a tried nil, carry the places learnt for the other tried reads into the next reading | It saved one reading of a board game, and it can keep what no longer holds: a place that may be nil can hand nil to the place that hands it back, so neither is dropped when nothing else gives them nil. The check of a reading does not see it, so a small game got another cartridge than a fresh build gives (4,096 bytes of one kind against 2,048), though it played the same. |
| Keep what setup made, or skip setup on later readings | Not built. On a small board game setup was 2 of a build's 45 seconds. Setup is the game's own Ruby, so what it makes can rest on things the build does not see, and each reading changes the objects it made. |
| Write the compiler so that YJIT leaves compiled code less often: `kind === x` in place of `x.is_a?(kind)`, and every field of `Walk` set in `initialize` | Built and measured. The exits fell from 15.1 million to 84,000 over two readings and the time did not move; one shape for `Walk` moved it by less than 1%. |
| Build with ZJIT in place of YJIT | A build takes about a third more instructions than with YJIT (the table above). |
| Keep a copy of a long Array and compare it with `eql?`, so that a turn of a setup loop beside it does not ask each item again | Not built. It takes about 7 instructions a number where asking takes 390, and only one test has both a long Array and a long setup loop. |
| In a reading that is to be thrown away, leave out the passes of `Builder#finalize_program` that shape what no later reading asks | Not built. A return put in before them, as a trial, built two PlayStation slices in about 6% fewer instructions, with the same bytes. It is not proven safe. The step that decides the next reading reads the tree those passes change (the routines called, what a handler names, what setup calls), and the bounded names note facts from the writes that those passes add. |
| Gather the statements `IR::Reach` finds under a node into one Array, in place of an Array for each node joined into its parent's | It took 0.7% fewer instructions on a PlayStation slice. |
| Keep an index of list declarations by name for `Builder#declared_list_node` | Not built. The search is up to 4.7% of a large game's build: a list declared among the statements run at power-on is found only after a walk of the whole program. An index must lose each line that a reading takes back, and no sure way to keep one was found. |


## Why it replaced the source rewrite

[The compiler's README](../../lib/vblank/ruby_compiler/README.md#why-it-exists) says why. The verbs
stay as they are; they are what the compiler emits into. The lowerings learn two new IR kinds, `stop` and `log`
(see [calls](calls.md) and [the debug log](debug-log.md)), and nothing else.
