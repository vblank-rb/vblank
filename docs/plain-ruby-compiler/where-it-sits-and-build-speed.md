# Where it sits, and how fast it builds

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

The compiler is a directory with one front door:

```
lib/vblank/ruby_compiler.rb      the front door: RubyCompiler.game_block(block, settings)
lib/vblank/ruby_compiler/        Walk, Places, Kinds, Constants, CoreEffects, Sites, NodeTable ...
```

This page is the design the compiler is built to. Where the first front end (the source rewrite in
`lib/vblank/dsl/plain_ruby*.rb`) does something else, the page says so.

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
rewrite with its Prism parse is a small part of a build, the game's reading (setup run and
recording) a few times more, the IR checks about half the reading, and the console's lowering most
of the build. Prism's parse is already in C and is a small part of the rewrite. On a scratch copy
of Pokemon Pinball (which builds only part way on this commit) Prism parsed all of the game's files
in a sliver of the time spent loading and rewriting them, and the first build on a cold machine
spent far longer compiling the game's own unpacking as C than in any Ruby phase.

So Prism is not where a build spends its time, and neither is the front end on the examples. The
compiler stays in Ruby, as the framework is. Budget: on every example and every VBlank game, the
compiler's reading (its rounds of the walk, any second run of setup, and its compiling walk) takes
no longer than the rewrite's reading of the same game. The walk interprets only per-frame code, and
setup, the heavy part, runs as Ruby at Ruby's speed; `once` keeps data work (unpacking art) out of
the walk. The prototype walked the copyright screen's per-frame code, both rounds, in a few
milliseconds. If a game misses the budget, the first fixes are in Ruby: cache each method's walk by
its known inputs, and walk a round only from what the last round changed. C is on the table only
with a measurement showing the compiler is the slow part after those.


## What the first front end did, and why the compiler replaces it

Today a game block runs once at build time with its per-frame lines patched as text: `if`, `&&`
and `x = 1` become calls that look at the value they are handed and record IR when it is a game
number. That works for the spelling it was written for. Every hard question (is this a game
number, is this part kept, is this Array a list the game changes) is answered by patterns in the
source, so each new spelling of one idea is a new bug or a new refusal. PLAIN_RUBY.md lists 94
"Don't" cases, and games carry workarounds such as `field = (@field ||= Thing.new(...))` in every
scene.

A compiler answers those questions from what the program does: which places per-frame code writes,
found on the real objects, and what kind of value reaches each one. The verbs stay as they are;
they are what the compiler emits into. The lowerings learn two new IR kinds, `stop` and `log`
(see [calls](calls.md) and [the debug log](debug-log.md)), and nothing else.
