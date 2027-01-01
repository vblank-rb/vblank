# The plain Ruby compiler

## Why it exists

A game author knows Ruby. They write a Struct, an Array and `s.y += s.vy`. They must not have to
know that a console has no Ruby and no heap, or which of their numbers the console must keep.

VBlank first answered this by rewriting the game's source text (`DSL::PlainRuby`, since deleted).
Ruby does not let a library change what `if` or `x = 1` means, so the rewrite replaced those lines
with calls and then ran the game once to record it. That made every hard question a question about
how the text was spelled, and each new spelling of one idea was a new bug or a new refusal. From
the list of refusals it left:

- **Is this a game number?** A method set `@open = true` and another tested `if @open`. The rewrite
  could not see that the game changed `@open`, so the test was decided once, during the build. The
  author had to add `game_variables :open` to the class.
- **Is this Array one the game changes?** `tally.counts[at] += 1` was refused when `counts` came
  through an `attr_reader`. The author had to move the same line into a method of the class.
- **Is this part kept?** A line that made an object in per-frame code ran on every pass. The author
  had to write `@field ||= Thing.new(...)` so that the build could tell that it was made once.

## What it is

- **Setup runs as real Ruby**, once, while the game is built.
- **Per-frame code is compiled.** The compiler walks its tree, as Prism parsed it, with the real
  objects that setup made. A place that per-frame code writes lives on the console. Everything else
  stays a Ruby value.
- **It builds through the same builder the verbs use.** The result is the same IR, so the checks
  and every console's lowering are unchanged.

It is not a Ruby parser (Prism is), not a Ruby VM (no Ruby runs on the console) and not a lowering
(it emits no machine code).

One rule governs it: **a line does exactly what Ruby does, or the build refuses it in plain words.**
A refusal is a cost. A silent wrong answer is the worst fault it can have.

## Options, and why not

Only the first was weighed at the time as a rival to the compiler. Those marked as added have no
record of being weighed: they were added when this page was written, for the reader who will ask.

- **Carry on with the rewrite.** It worked for the spellings it was written for, and games already
  ran on it. But its faults had no end: the next spelling was always the next bug, and games
  collected workarounds.
- **An interpreter or VM on the console.** *(Added for the reader.)* Ruby's objects, method lookup
  and garbage collector would have to fit in a small console's memory, on each CPU VBlank targets.
  Every line of game code would then pay for dispatch out of a frame that the console's own games
  spent on native code.
- **A compiler from Ruby's bytecode.** *(Added for the reader.)* YARV's instructions are private to
  one Ruby version and can change in the next. They have also lost much of what a good error needs,
  and the compiler would still need the setup objects and the analysis of which places are written.
- **mruby, or a subset language of VBlank's own.** *(Added for the reader.)* mruby is still a VM. A
  language of our own gives up what the author already knows, plus the gems, editors and tests that
  work on Ruby, and setup could no longer be any Ruby at all.
- **Type-annotated Ruby.** *(Added for the reader.)* Annotations would tell the compiler which
  values the console keeps and of what kind. They would also make the author state what the
  compiler can find from the real objects and the writes to them.
- **Operator overloading alone.** *(Added for the reader as a rival. What was decided at the time,
  on 29 November, was whether to keep `var` beside the compiler, and the answer was plain Ruby
  numbers instead.)* This is the older style: `var` gives a handle, and its operators record IR as
  the block runs. It needs no compiler. But Ruby calls no method for `if`, `&&` or assignment, so
  tests and locals need words of their own, and the code stops reading as Ruby.

## How it came about

1. **The DSL** (July 2026). Every line is a verb or a method on a handle. It becomes hard to follow
   as a game grows.
2. **The builder handed to Ruby classes** (late July). A whole screen could be a class in its own
   file. The result was an awkward hybrid: Ruby's structure, with the DSL inside every method.
3. **Plain Ruby by source rewrite** (late October). Game code finally looked like Ruby, with all
   the limits of guessing what the author meant.
4. **This compiler** (design and first commit 28 November). Built in this order: tests, loops and
   the game's methods; objects made while playing; Arrays; `nil`, Hashes and Strings; then every
   example. The rewrite was deleted on 15 December.

A few problems changed the design on the way:

- **A write can come after the read that depends on it.** A routine's write, read earlier in the
  loop, folded to its starting value. So the game is built again until a build finds no written
  place it did not know of, and some decisions and refusals are taken only once the build is
  settled.
- **A console has no heap, and a game keeps the objects it makes.** Each such class gets a room: a
  fixed number of slots set aside before the game starts. A slot counts its holders, the places
  that outlive the pass. It is free when there are none, and when the pass that made it or last let
  go of it is over. Until then, a local of that pass can still read it.
- **`nil` needs somewhere to live.** An object slot or a Symbol has a spare value for it. A number
  has none, so a number that may be `nil` keeps a companion byte beside it.
- **An Array made every frame must give its space back.** An Array has no list of holders to count.
  So the compiler works out which Arrays a later line can still reach through a variable, and a new
  Array takes a row that none of them is in.

## Did it work

Much of how game code looks came with the rewrite. What the compiler took away is the lines an
author wrote only for the build. A door that a game opens, as the rewrite needed it:

```ruby
class Door
  game_variables :open   # or the build refuses the test on @open

  def initialize(build)
    @open = false
    build.func(:open_door) { open! }
    build.func(:draw_door) { build.draw_rect_at 0, 0, 4, 4, :green if @open }
  end

  def open! = @open = true
end
```

Now it is the Ruby alone:

```ruby
class Door
  def initialize(build)
    @open = false
    build.func(:open_door) { open! }
    build.func(:draw_door) { build.draw_rect_at 0, 0, 4, 4, :green if @open }
  end

  def open! = @open = true
end
```

The aim was a fairly narrow set of things that will never work (`eval`, say), and many things that
work but may be slow, where the profiler knows and suggests another way. The first half is met: what
a console cannot do is refused by name. The second is met in part. The list is wider than what the
rewrite built, but some Ruby is still refused as "not built yet", and the per-line "this is slow, a
faster way is" warning in the design is not built.

## Where to look

| File, in this directory unless it says | What is there |
|---|---|
| `../ruby_compiler.rb` | The front door: the game's block and the compiler's settings |
| `source.rb` | Finds a block's Prism tree from the block |
| `walk.rb` | Compiles per-frame code from that tree. Start reading here |
| `places.rb` | Which places per-frame code writes |
| `named_numbers.rb` | A verb handed a number by its name, such as `roll :hp, 1..6` |
| `setup_writes.rb` | A number of the setting up written on the console, read from its variable after |
| `known_writes.rb` | What a statement the console runs leaves in a number, where the build knows it |
| `stale_reads.rb` | A line that uses a field or a block's local after the console wrote it |
| `stale_fields.rb` | A field of an object the console counts, kept from a later line of setup |
| `stale_field_stand_in.rb` | What such a field holds until the setting up ends |
| `stale_field_lines.rb` | The line that used such a field |
| `stale_field_fix.rb` | What the refusal of that line says to write |
| `kinds.rb` | What kind of value a place holds, and the variable that holds it |
| `branches.rb`, `loops.rb` | Tests and locals; loops, `break` and `next` |
| `methods.rb` | Calls on the game's own objects, and their fields |
| `self_calls.rb` | A method that calls itself, made into one routine. `../ir/self_calls.rb` keeps each call's numbers |
| `making.rb`, `object_room.rb` | Objects made while playing, and the slots they live in |
| `array_room.rb`, `row_liveness.rb` | Arrays on the console, and when an Array's row is free |
| `nil_places.rb` | Places that may hold `nil` |
| `unmade_handles.rb` | Nil tests of a sprite or background whose line may not have run |
| `constants.rb` | Which constants per-frame code can name |
| `node_table.rb`, `refused.rb` | A decision for every kind of Prism node, and the one error |

How it is tested is in `.claude/rules/ruby-compiler.md`. What an author can write is in
`PLAIN_RUBY.md`. A worked build and the design, rule by rule, start at
`docs/plain-ruby-compiler.md`.

**When a build is slow**, read `docs/plain-ruby-compiler/where-it-sits-and-build-speed.md` before you
measure or change anything: why a game is read more than once, and what was tried and dropped.

**Before you set a trace** (`TracePoint`), read `docs/plain-ruby-compiler/watching-setup.md`. One
over the whole process slows every build that follows in it, so a trace on the game's own code goes
through `KeptTraces`.

**Before you write a new analysis**, look its problem up in
`docs/research/ruby-compiler-prior-art.md`. It names each hard problem here as the research and
other compilers name it, says how they solve it, and says which file already answers the same
question.

A file that works something out about a game ends its class comment with a `Method:` line: the known
method it uses and who to read, or that it is our own and what forced it.
