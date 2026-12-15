---
paths:
  - "lib/vblank/ruby_compiler/**"
  - "test/all/vblank/ruby_compiler/**"
  - "test/lowering/gba/vblank/ruby_compiler/**"
  - "test/ruby_answers.rb"
---

# The plain Ruby compiler's tests

- **Right is what Ruby does.** A case is played as Ruby and as a game and compared as each pass ends, never after
  the last alone (`RubyAnswers#agrees`, `on: COMPILER`). What the compiler does not build is refused naming the line
  (`refused`), and Ruby's own error stops the game in Ruby's words (`stops`). Nothing else is an answer.
- **A refusal is only for what a console cannot do.** Where every value a name, key, String, Symbol, block or
  handle can hold is known when the game is built, build it as a pick among those, with a small number or a flag
  kept beside it; a value's kind can be kept the same way. Refusing what can work, to save effort, is a fault, and
  so is a refusal that stands in for a silent wrong answer a fix would have avoided.
- **Except a shape outside the VBlank way** (the operator, 2026-12-15; the way is written by the VBlank-way page):
  it may be refused though a console could build it, but only by a refusal of its own that names the shape and
  prints the VBlank way to write it, never the generic "not built yet". A shape that builds today stays built.
- **A program without the feature builds the same bytes as before.** Costs are held in
  `test/lowering/gba/vblank/ruby_compiler/`.
- **Run** the files the change touches, then `rake test:compiler` once. `ruby tools/compiler_faults.rb` plants known
  mistakes and says which the tests miss. Coverage needs the plain runner:
  `COVERAGE=1 TESTOPTS=--no-ractor rake test:compiler`, then
  `ruby tools/uncovered_branches.rb lib/vblank/ruby_compiler`. Code run inside `SetupWatch`'s TracePoint is never counted.
- **Add a case** for a new branch, and for a mistake on an old one: an edge value, an order of evaluation, two names
  for one object, a state over many passes, a refusal's words. Another spelling is no case.
- **No test draws a random program.** `rake test:compiler:random` is for a minute while a piece is built. What it
  finds becomes a written case.
- **Faults that recur:**
  - A fact (known, not nil, which class) that outlives an undo, a side of a branch, a write through another name, a
    call, or a later round of a loop.
  - A value read where it is used, and not where Ruby read it.
  - Identity lost as an object or an Array passes into another place.
  - A decision taken part way through the walk, before a later line shows it wrong.
  - A rescue that hides a fault of the compiler's as a refusal.
  - Source compared as text in place of trees.
  - A value of the walk's own (a `PlayedRange`, `ENDS_BY_LEAVING`) handed to Ruby's `===` or kept as a game's.
  - A check that a real build makes and a test's does not.
  - A shape that built before, refused now.
