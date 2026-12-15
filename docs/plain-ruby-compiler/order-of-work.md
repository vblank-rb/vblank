# The order of the work, and each part's answer key

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

This is the order the compiler was built in, kept as the record of it. It was built beside a source
rewrite and checked against it. The rewrite and the `plain_ruby:` setting have since been removed, so
where a step names them, it tells how the work went, not how the code is now.

```
1 opt in, refuse, node table --> 2 the core --> 3 collections and costs --> 4 the debug log
                                                                   \
                                                                    5 each game, in its own repository
```



1. **Opt in, refuse, and the node table** (the epic's second task). A minimal game builds on
   `plain_ruby: :compiled`; the one error; the constant rule and its `allow:`; the node-table test. Answer key: Ruby
   through `test/ruby_answers.rb`, and this page.
2. **The core** (third task): numbers, fractions, flags, states, tests, loops, jumps, errors and
   the `stop` kind on every lowering, methods, parts, Structs, Data, `once` and what it reaches, making
   sites and rooms, choices, tagged values, `CoreEffects`, the written-place fixed point, the
   prelude's number methods, `division:`. `RubyAnswers` gains a way to play each case on both front
   ends; the `refused` cases the appendix gives to this task become `agrees` cases on the compiler.
   Answer key: Ruby, then the rewrite where it agrees with Ruby; a difference is named as the
   compiler's bug or the rewrite's.
3. **Collections and costs** (fourth task): Arrays, Arrays of Arrays, pools, Hashes, text, rooms
   for collections, the prelude's collection and text methods, the cost warnings. Every example
   builds on the compiler and plays the same over a fixed tape. Answer key: Ruby; every example on
   both front ends, screen and sound compared, with the compiler on `division: :toward_zero` where
   the example divides a number that can be negative; `rake emitted:check`, with growth reported.
4. **The debug log** (fifth task), after the core: the `log` kind on every lowering.
5. **Each game** (the remaining tasks), by that game's own session, in its own repository: turn the
   setting on, remove the rewrite's workarounds (`VBlank.require_game_file` becomes
   `require_relative`; `x = (@x ||= ...)` becomes `x = once { ... }`;
   `game_variables` lines kept only for names and saves; checks that test a value's class removed),
   and play the game's tapes on both. "Plays the same" compares the compiler on
   `division: :toward_zero`, since the rewrite rounds toward zero; a game that then moves to Ruby's
   division lists the differences that follows in the game's own notes. Answer key: the game's tests and
   tapes, and the original.

