# Where it sits, and how fast it builds

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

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

Measured on this design's branch: on the largest examples, the
compiler with its Prism parse is a small part of a build, the game's reading (setup run and
recording) a few times more, the IR checks about half the reading, and the console's lowering most
of the build. Prism's parse is already in C and is a small part of a build. On a scratch copy
of Pokemon Pinball (which builds only part way on this commit) Prism parsed all of the game's files
in a sliver of the time spent loading them, and the first build on a cold machine
spent far longer compiling the game's own unpacking as C than in any Ruby phase.

So Prism is not where a build spends its time, and neither is the reading of the game on the examples. The
compiler stays in Ruby, as the framework is. Budget: on every example and every VBlank game, the
compiler's reading (its rounds of the walk, any second run of setup, and its compiling walk) takes
no longer than the removed rewrite's reading of the same game did. The walk interprets only per-frame code, and
setup, the heavy part, runs as Ruby at Ruby's speed; `once` keeps data work (unpacking art) out of
the walk. The prototype walked the copyright screen's per-frame code, both rounds, in a few
milliseconds. If a game misses the budget, the first fixes are in Ruby: cache each method's walk by
its known inputs, and walk a round only from what the last round changed. C is on the table only
with a measurement showing the compiler is the slow part after those.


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
| Try no read as nil | The board game took 5 readings and 376 billion instructions, but games that Ruby plays on stopped. |
| Go on reading after a class is found to need a room, in place of stopping there | It saved one reading at most. |
| Follow "may be nil" along the writes a reading recorded, in place of one step of it a reading | Not built. It saves one reading of the board game's ten, and it can mark a place the walk would not, which changes cartridges. |
| After a read is stopped, drop only the facts that came from it, in place of all of them | Not built. One reading at most, and a fact kept after it stops holding is the fault that sank the early tries. |
| Stop a read at the first reading that refuses it, without waiting for one that finds nothing new | Not built. One reading, and it can stop reads that a settled build would not. |
| Run a `once` with no watch until the build settles, then read the game one more time with the watch on, and start again where that finds a `once` that must be made as the game plays | It cut a small board game's fresh build with one `once` by a third, and it was wrong twice. A `once` that ran unwatched could print, change a part or stop the build before the watch found it, and one source could give two cartridges, by what an earlier build had kept. Setting the watch on the methods that the `once` can call takes away more of the cost, and the `once` never runs unwatched: where the list of those methods rests on a guess that can be wrong, the watch goes on everything ([Watching setup](watching-setup.md) names the guesses). |
| Keep the program's nodes by kind, and its routines by name, until a write | It saved 1.6% of the board game's build on the Advance, with the same bytes, and 5% was asked of it. It saved 3.3% with writes to lists unwatched, which is not safe. Most of a walk's cost is the work done at each node, which an index keeps. |
| Start an edited game from the places its last build found, each named by its file and line | `vblank run` did, and stopped; `vblank build` never did. A place can hold itself up after the edit has taken its reason away, and checking that a reading writes every place it was given does not see it. In each of 12 small games written to try it, a mistake the author had mended went on being said in every later build. In one, a field that held a Symbol before the edit was still kept as one, and the game stopped where a build from nothing plays. Two places that hand nil round between themselves also gave another cartridge from the same source. Building from nothing costs up to 38% more work for a small edit in `vblank run`. On a small board game, a changed number took 394.7 billion instructions and 6 readings, and takes 499.6 and 10 from nothing. On another game, it took 323.0 and 5, and takes 443.6 and 8. A line added above the rest took that game 322.7 and 5, and takes 444.2 and 8. The board game lost the places after such a line, so there it took 532.5 and 11, and takes 498.6 and 10. It was chosen all the same, since a build is to give what its source says: an author who mends a mistake must not go on being told of it, or have the game stop, or get another game than a build from nothing gives. An unchanged game still starts from all its last build found, in one reading. |
| Keep the answers to the nil questions too, the reads that stop the game among them, where the method each came from and all it calls are unchanged | Not built. Each of the two games would have built in one reading, saving 9 and 7, but it can play wrong. A read stops the game because a method elsewhere refuses its nil, and the edit takes that line out: the kept stop stays, and the game stops where a build from nothing gives nil. The method that refused reads the value, and the method the read is in does not call it, so a rule about what a method calls misses it. A sound rule needs a record of where each value goes, which the compiler does not keep. The answers kept without the stops are refused by the first reading, which costs one reading more than a build from nothing. |
| Have `vblank run` start an edited game from the places it plays, each named by the path to its node, so that an edit above it does not lose it | Built and reviewed twice, with what kind of thing each place holds kept too, then tried a third time without the kinds. With them, a mistake the author had mended went on being said, or went on stopping the game. Without them it saved 3 readings of a small board game's 10, but only 7% of its instructions, since the first readings are the short ones; another game saved 1 of 8, and 2%. One of the board game's 3 needs only the places; the other 2 need the classes known to need a room as well. And a place alone can go stale. In `if on`, `on = false`, `x = nil`, `end`, the edit takes out the only other line that sets `on`. A build from nothing takes `on` for false and never reads the block. A build that starts with `on` known reads it, finds `on` written there, and so keeps it, and goes on saying that `x` may be nil in every later build. To catch it, a build would have to show that each kept place can be reached from nothing, as [conditional constant propagation](https://dl.acm.org/doi/10.1145/103135.103136) does. |


## Why it replaced the source rewrite

[The compiler's README](../../lib/vblank/ruby_compiler/README.md#why-it-exists) says why. The verbs
stay as they are; they are what the compiler emits into. The lowerings learn two new IR kinds, `stop` and `log`
(see [calls](calls.md) and [the debug log](debug-log.md)), and nothing else.
