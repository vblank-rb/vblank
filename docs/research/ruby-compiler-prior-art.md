# The Ruby compiler's hard problems, and who solved them before

The plain Ruby compiler (`lib/vblank/ruby_compiler/`, 30,013 lines without comments) grew one
problem at a time. Nearly all of those problems have names, standard methods and other tools that
solve them. This page gives the names, says how ours compares, and ends each with a judgement.

**How to use it.** Before you write a new analysis (code that works out facts about a game without
playing it), find your problem in the table. If it is there, start from what the table names.

**The short answer.** The design is sound, and it is a known one. The compiler runs the known part
of a program and writes code for the rest, which is called *partial evaluation*. What costs us is
that the same few analyses are written many times over: at least seven answer "what may this place
hold", about twenty lists say what a statement writes, and eight pieces of code work out a number's
range. The standard cure is one of each, or two where two questions differ.

Read against `main` at `d9765bf74` and, where it changes ranges, the `picked-values` branch at
`f1f192f21`. Everything linked was read, in full or in the part named, unless the text says
otherwise.

## The problems

"Lines" are code lines without comments, of the files that mostly do that job, so they overlap a
little. "Bugs" is a rough count: 264 bug reports mention the compiler, sorted by one reader from
their titles. Another 50 or so are about Ruby that was refused and need not have been.

| # | Our problem | Its name elsewhere | Lines | Bugs | Ours is |
|---|---|---|---|---|---|
| 1 | Known at build time, or changing in play | Partial evaluation | 3,000 | 27 | Standard |
| 2 | A stand-in answers for the number | Staging errors | in 1 | 11 | Standard, with holes |
| 3 | What a place may hold | Points-to analysis | 1,300 | 9 | Standard, seven times over |
| 4 | The kind of value held, and nil | Type inference | 2,600 | 9 | Weaker: a fact per case |
| 5 | A value picked in play | The Trick | 600 | 4 | Standard |
| 6 | Order of reads and writes | A-normal form, SSA | 1,200 | 20 | Weaker: marks and undo |
| 7 | What a call writes | Mod/ref summaries | 550 | in 1, 6 | Standard, many times over |
| 8 | A number's range | Interval analysis | 1,000 | 4 | Standard, with copies |
| 9 | Things made in play, no heap | Pools, counting | 3,400 | 19 | Standard |
| 10 | Reading a method once | Procedure cloning | 1,100 | 27 | Weaker: copied by value |
| 11 | Errors naming the line | None found | 1,100 | in 2 | Our own |
| 12 | What runs after a line | Control flow successors | 60 | 0 | Weaker: a trace for the rest |
| 13 | A trial walk, taken back | Backtracking, tentative parsing | 100 | 1 | Our own |
| 14 | A method that calls itself | Hybrid stack model | 450 | 0 | Standard, with two changes |
| 15 | Which reads gave a refused line its nil | [Backward program slicing][39] | 90 | 0 | Standard, over data alone |
| 16 | A sprite, or nil before its line has run | A constant that can be None ([`SomePBC`][13]) | 100 | 1 | Standard, with a byte for the pointer |

The bugs of 10 include every slow, large or memory-hungry build, since reading code again was a
common cause. Mending 10 was tried and set aside (below), so it is not on the shortlist.

## The shortlist

In order of what each saves against what it risks. The line counts for what would go are estimates,
except where they say measured.

### 1. One range analysis for the whole run

**Goes:** `bounded_names.rb` (89 lines, measured) as that branch lands it, with the bookkeeping
that feeds it. **In its place:** a question to `IR::Backends::NumberRanges`, which the build
already runs moments later for other checks. `IR::KnownSizes` stays: it follows a routine line by
line, and that is a different question.

**Tried.** Both were asked for the same variables, in six test files and in every example. Of 104
bounds, the two agreed on 84. `NumberRanges` proved more on 20. The new code proved more on none.

**What could go wrong.**

- A bound taken from an unfinished build can be false in the next, because a number that build took
  for fixed starts to change. The branch already asks each bound again in the next build and drops
  one that fails. That must stay.
- It must be asked twice in a build, before and after the passes that remove copies. When it was
  asked only after, it lost bounds on the copies removed.
- It must be given the lines that set variables at power-on, which join the program later.
- Raw instructions can write anything, and `NumberRanges` does not look for them. The new code
  does, and that guard must come along.
- One ask took up to 0.2 seconds on the largest example. It should share a run with the check that
  follows.
- Tighter bounds remove more checks, so cartridges change.

**Cheapest experiment:** half a day. The comparison above, made into the real change, then the
cartridge sizes recorded.

### 2. One table of what each statement reads and writes

**Done.** Each class in `ir/nodes.rb` declares what it reads and writes (`IR::Accesses`). A test
holds the declarations to what the interpreter does, and a kind that declares nothing can do
anything. `IR::Accesses.over` adds it up through routines, scenes and handlers. A pass that asked
which variables a statement names or writes now asks the node.

**What stays listed asks another question.** Which statements do nothing but write one variable
(`Unchanging::VARIABLE_WRITERS`, held to the declarations by a test) or change a list
(`KnownSizes::LIST_WRITERS`), which names a statement mentions at all, and what one processor's
registers survive. `setup_writes.rb` and `per_frame_verbs.rb` keep their own.

### 3. One graph of which value goes where

**Goes:** the collecting and following inside `choices.rb`, `array_pools.rb`, `state_names.rb`,
`state_flow.rb`, `nil_sources.rb`, `nil_answers.rb` and `var_copies.rb`. They hold 1,311 lines
together, of which perhaps 350 do this. The first two have near-copies of the same four methods
(`note_given`, `note_flow`, `held_at`, `decide!`). **In its place:** one class of about 150 lines.
A place is a dot, each assignment is an arrow, and each dot gathers what its arrows bring until
nothing changes. What it gathers (objects, Arrays, names, "may be nil") is a setting.

**What could go wrong:** two of the seven read the finished program and five note things during the
walk, so they see different lines. Joining those two groups is a second step. Special rules hide in
each copy.

**Cheapest experiment:** a day. Write the class, move `Choices` and `NilAnswers` onto it, and
compare the facts they produce over the compiler's tests. If the rules do not fit, stop.

### 4. One fact for "what kind of value is held here"

**Goes:** about 20 of the 60 or so kinds of record in `places.rb`: one says that a place may be
nil, another that it holds words, another that it mixes numbers and nil, and so on. **In its
place:** one fact that maps a place to a kind, and one method that joins two kinds. RPython does
this with a small set of classes and one [`union`][1] for each pair. A new mix is then one entry,
not a new fact with its own checks in the walk.

**What could go wrong:** this is the middle of the compiler, and every kind has code around it.
Some facts are not kinds and must stay.

**Cheapest experiment:** a day. Write the joining method alone. Feed it the facts that the examples
and tests already find, and see whether it gives the same final kinds.

### 5. Find out which shortcuts earn their lines

**Goes:** perhaps some of the eight shortcuts that changed nothing in fifteen examples (see "What
the shortcuts are worth"). **In its place:** the plain form, which exists already. Each shortcut
removed is a proof that can no longer be wrong.

**What could go wrong:** the examples are small. A shortcut useless here may carry a large game.

**Cheapest experiment:** half a day. The same measurement on two of the large games built on
VBlank. Remove only what also does nothing there.

### 6. The large option: name every value once

**Goes, in the end:** much of `order.rb`, `known_fields.rb`, `known_writes.rb`, `stale_reads.rb`,
`below_loop.rb`, `var_copies.rb`, `unneeded_copies.rb` and `shared_slots.rb`: 1,169 lines, plus
some 50 places in the walk that must remember to forget a fact, note a write or undo. **In its
place:** *static single assignment* (SSA), where each write makes a new name, so a value read
earlier cannot change later. Copies, stale reads and "what is still known after this" become one
look-up. It can be [built directly from a syntax tree][2] (sections 1 and 2 read), while walking
it.

**Its cost:** weeks, not days, in the part that is hardest to test. Every console's lowering reads
today's statements, so the names should live beside the program, not replace it. Do not start until
2 is done, because this needs to know what each statement writes.

**Cheapest experiment:** a day. Number the values of the finished statements of the examples,
change nothing, and count the copies it says are not needed and we keep, and those it says are
needed and we drop. If both are near nought, stop: we have already paid for what it gives.

## Right as it is: leave alone

- **Setup runs as real Ruby.** GraalVM's Native Image does the same for Java. It is why the
  language the compiler accepts can be so wide.
- **Building again until nothing new is found.** Shed Skin does this too. The fifteen examples
  settle in one to three builds. Rerunning only what a new fact touches, as RPython does, would
  save little here. A large game has been reported at six, so ask again if such builds stay slow.
- **Facts only ever get added.** Spinel lets them go both ways, and its notes are a list of builds
  that never settled because of it.
- **One line built for each value it could be** (problem 5). It is the textbook method.
- **Objects as their fields, then as slots counted by who holds them** (problem 9).
- **The interpreter as the answer key,** and refusals that name the line.

## What a change of analysis must not lose

The fact families that recur in our bugs are listed in `.claude/rules/ruby-compiler.md`. Two of
them decide whether any item above works: a fact must not outlive an undo, and a fact must not
outlive a write made through another name.

## What the shortcuts are worth

Fifteen examples were built for the Advance with every shortcut on, then with one off at a time
(`VBLANK_PLAIN`). Each was played for four seconds with no buttons, then holding right and pressing
A, then holding right and pressing Start. Two are not in the table. `branches_not_taken` stops the
build when it is off. With `parts_by_value` off, nine of the ten examples that make objects in play
are refused, and the tenth grew 324 bytes.

| Shortcut off | What changed |
|---|---|
| All that can be off | Eleven of fifteen changed: 60 bytes smaller to 732 bigger |
| `copies_dropped` | Up to 48 more variables. **Two examples got faster** (below) |
| `narrow_tables` | One example, 256 bytes |
| `floors_of_nonnegatives` | One example, 260 bytes |
| `ends_in_order_over_the_run` | One example, 228 bytes and 20 instructions a frame |
| `place_checks`, `loop_places` | Two or three examples, 36 to 172 bytes |
| `sizes_in_flow` | Two examples, 88 and 112 bytes |
| `item_against_variable` | One example, 64 bytes |
| `copies_left_out` | 28 bytes smaller to 80 bigger; three examples do not build |
| The eight below | Nothing, in any of them |

The eight are `not_nil`, `class_narrowing`, `known_once_part`, `array_tables`, `row_reuse`,
`replaced_arrays`, `copied_routines_merged` and `library_fields_unsearched`.
`library_fields_unsearched` is only for build time, which was not compared.

**Dropping copies can make a game slower.** With `copies_dropped` off, the ray caster runs 28,608
instructions a frame in place of 31,062, and the corridor 720 fewer. The step that removes copies
of fields does it. The other two steps under that switch make no difference. A likely reason is
that the copy was a value worked out once, and is now worked out where it is read, but that was not
traced. Other compilers ask what a move costs before they make it, and ours should.

## The three counts

How many times does the tree answer the same question, in the compiler, the shared program form and
the consoles together?

**Ranges: eight. Two should do, and one small helper.** `NumberRanges` (the whole run),
`KnownSizes` (one routine, line by line), `BoundedNames` and `CountedWhiles` (new on the branch),
the compiler's own `number_below` with `LoopPlaces`, `ControlFlow#index_known_below`, the Genesis
lowering's list of indexes already checked, and the Ruby printer's `range_of`.

- `BoundedNames` can go (shortlist 1). `range_of` probably can.
- `number_below` and `index_known_below` answer from the shape of one expression, at once, while
  code is written. That is worth keeping, but it is one function written twice.
- `CountedWhiles` proves a range from a loop's shape. Whether `NumberRanges` proves the same was
  not tried.
- `KnownSizes` and the Genesis list follow the order of lines. They stay.

**Writes: about twenty over the program form, one of which is right.** `RoutineFlows` is a true
summary through calls. The others include `Unchanging`, `Reach`, `KnownSizes#writes_of`,
`UnneededCopies.names_in`, `KnownWrites`, `NameWrites`, `BoundedNames`, the check for a loop that
never waits, and lists in the Genesis, Advance and Super Nintendo lowerings. One table and one
summary can serve nearly all (shortlist 2). There are also 14 lists of Ruby's own write syntax, in
nine compiler files. Those are a separate table, since they read source. One shared list should do.

**What a place may hold: seven, and one could serve** (shortlist 3). A further ten or so searches
walk the objects setup made, looking for a path to one. They are a different question, but mostly
the same search written again, and one search with a "stop here" test should serve them.

So: one of each is right for writes and for reachable values. For ranges it is two, one for the
whole run and one that follows the order of lines.

## Problem by problem

### 1. Known at build time, or changing in play

*Files: `places.rb`, `walk.rb`'s core, `setup_writes.rb`, `setup_word_tests.rb`, `stale_reads.rb`,
`changing_numbers.rb`, `setup_watch.rb`.*

**The method.** A partial evaluator splits values into *static* (known now) and *dynamic* (known
later), computes the first and writes code for the second. If it decides from the values as it
goes, it is *online*. If it decides everything first, it is *offline*. Ours is online with a second
build: it takes a value for fixed, and builds again when it finds a line that changes it. [Jones,
Gomard and Sestoft's book][3] (sections 4.4.7 and 7.2) says online finds more and its price is the
risk of never ending or of useless copies of code. Both have happened to us.

**Who does it.**

- [Native Image][4] runs a Java program's initializers at build time, keeps the objects, and
  follows what can be reached from them until nothing new appears. That is our setup, and our
  search for what per-frame code can reach.
- [RPython][5] starts from live Python objects too, and keeps the places that read each field. When
  a field's kind widens, only those are looked at again.
- [Shed Skin][6] goes in rounds, as we do: run, observe, start again from a clean graph with what
  was learnt.
- [JAX][7], [Zig][8], [D][9] and [Terra][10] make the author mark what is known at build time. JAX
  stops with an error where a test needs a value it does not have.

**Judgement: standard, and the harder form of it.** Nobody marks anything in a VBlank game, so the
compiler must notice for itself. By their titles, most of the 27 bugs are one shape: setup used a
number and the build kept that answer. The tools that ask for marks do not have that problem, and
the ones that do not ask run only initializers whose effects they can see. So the watchers are the
price of the promise, not a mistake. They could share more code than they do.

### 2. A stand-in asked a question meant for the number

*Files: `stand_ins.rb`, `kinds.rb`, `core_effects.rb`, `handle_numbers.rb`.*

While building, a console number is an object that stands for it. Ruby's own methods can be handed
that object. `[a, b].max` then compares two stand-ins and answers at once, wrongly. JAX has the
same stand-ins. It [makes them refuse][7] to become true or false, so a mistake is an error and
never a wrong answer.

**Judgement: standard, with holes where a stand-in still answers.** The rule to hold is JAX's: a
stand-in never answers `==`, `hash`, `<=>`, `to_s` or a test by itself, except to the compiler.

### 3. What a place may hold, and two names for one object

*Files: the seven in shortlist 3; also `held_by.rb`, `path_search.rb`, `outside_reach.rb`.*

**The method.** *Points-to analysis* works out, for each name, the set of objects it may refer to.
[Andersen][11] (chapter 4, opening sections read) treats `a = b` as "a may hold all that b may" and
repeats until it settles. [Steensgaard][12] (opening read) treats it as "a and b now hold the same
set", which is faster and less exact. RPython keeps a set of objects for each place, with a flag
for None ([`SomePBC`][13]). [Go][14] builds one such graph for all its allocation decisions.

**Judgement: ours are Andersen's method, written seven times.** Array pools then join every place
that may share an Array, which is Steensgaard's. Both choices fit their use. A game's graph is
tiny, so the exact method costs nothing.

A loop the game plays is walked once, so a name read above a new Hash in the loop must hold what a
later line of the round gives it. `loop_rounds.rb` notes such a read, and the build that follows
makes the Hash before it: the loop's fixed point, reached by building again.
One literal line is one Hash, which is the allocation-site abstraction. So a second name kept
over rounds, as `prev = cur`, would read the newest numbers where Ruby keeps the old Hash.
`second_names.rb` refuses it, by the order of the lines in the loop. A name a method answers, a
Struct's field, and a field kept over passes with no loop written are not seen: known gaps.

### 4. The kind of value, and nil

*Files: `kinds.rb`, `mixed_kinds.rb`, `mixed_calls.rb`, `nil_places.rb`, `nil_calls.rb`,
`nil_operators.rb`, `words_kinds.rb`.*

**The method.** Give each kind a place in an order from exact to vague, and define the join of any
two. Then a place's kind is the join of all that is written there. After `if x`, x is not nil
inside.

- RPython joins as shown in shortlist 4. Its `SomeInteger` even carries "never negative".
- [Crystal][15] narrows nil for local variables only. A field can change between the test and the
  use, so the author must copy it to a local first. [Sorbet][16] narrows in the same way.
- [TypeProf][17] runs Ruby on kinds in place of values, and is the closest thing to our walk with
  every value played.
- Spinel (its `docs/internals/analyze-ir.md`) finds one type for each expression in rounds, and
  falls back to a boxed value.
- **A thing the build made, or None.** RPython joins the two into "that object, can be None"
  ([`SomePBC`][13]). Only a test plays: a plain use is neither checked nor refused, and the guarded
  side drops the flag. `unmade_handles.rb` follows this for a sprite. RPython tests a null pointer.
  A sprite has none, so a byte says whether its line has run. Going back to the build's own answer
  where a test's other side cannot be built is ours: RPython stops the translation there.

**Judgement: weaker than the standard for kinds, stronger for nil.** We narrow fields too, which
Crystal refuses. That is right for a game, where nothing else runs in between. But it is only as
good as our knowledge of what a call writes (problem 7).

### 5. A value picked in play where a verb wants one fixed

*Files: `picked_names.rb`, `picked_lists.rb`, `choice_calls.rb`.*

**The method.** If a value is unknown but must be one of a few, test for each, and build the code
once for each with the value known. The book calls this [The Trick][3] (section 4.8.3), and [Danvy,
Malmkjær and Palsberg][18] (opening read) show why it is sound. RPython keeps a small set of
functions as [one byte that numbers them][19], which is our picked name.

**Judgement: the standard method. Leave it.** The book adds one warning: the code's size follows
the size of the set. So the set should come from problem 3's graph and be as small as it can prove.

### 6. The order of reads and writes

*Files: `order.rb`, `known_fields.rb`, `unneeded_copies.rb`, `shared_slots.rb`, `var_copies.rb`.*

Ruby reads `a` before it runs `b!` in `a + b!`. If the code for `a` is written later, it reads the
new value.

**The method.** [A-normal form][20] (opening read) gives every intermediate result a name at the
moment Ruby would work it out. SSA goes further, as in shortlist 6. Extra names are then removed by
one well-understood pass. [Numba][21] puts Python into SSA too.

**Judgement: weaker.** We keep the expression and a mark of when it was read, look through the
statements since, and copy only if something wrote to it. That is right when every write is seen,
and several of these bugs are one that was not. The safe order is the reverse: always copy, then
remove copies with a proof. `copies_left_out` off is that mode, and it does not build three of
fifteen examples, so the safe path is not kept working.

### 7. What a call writes

*Files: `known_writes.rb`, `game_tests_on_way.rb`, `setup_wait_reads.rb` (what a `once_a_frame`
block reads at a wait of the setting up), `ir/routine_flows.rb`, `ir/unchanging.rb`, and
the lists in shortlist 2.*

**The method.** For each routine, one *summary*: the set it may write and the set it may read, with
those of the routines it calls added in, callees first. LLVM does this in [`function-attrs` and
`globals-aa`][22]. RPython's whole [`WriteAnalyzer`][23] is under 200 lines: each operation says
what it writes, and "anything" is a legal answer.

**Judgement: `RoutineFlows` is the standard method. The rest are copies of its first step.**
RPython's habit worth taking is the default. A statement nobody described must mean "writes
anything", never "writes nothing".

### 8. Ranges

*Files: `ir/backends/number_ranges.rb`, `ir/known_sizes.rb`, `ir/sum_chains.rb`, and those counted above.*

**The method.** [Cousot and Cousot][24] (sections 1 and 9.2 to 9.3 read) keep a lowest and a
highest for each variable. A loop could raise the highest for ever, so after a few rounds it jumps
to "no limit" (*widening*), then steps back down where a test allows (*narrowing*). `NumberRanges`
does both. [ABCD][25] (first sections read) asks only about the index in hand, and also knows facts
between two variables, such as "i is below this Array's length".

Two values joined in one variable can lose their ranges: `a = x + 1` and `b = a + 1`, with `b` kept
in `x`'s place, read as a count that never ends. `IR::SumChains` keeps such a pair apart. That is
ours; a compiler that works ranges out before it shares registers has no need of it.

**Judgement: standard, with copies beside it.** If an index is one day bounded by a size that
changes in play, no interval can say so. ABCD is the method to read then.

### 9. Objects and Arrays made in play, with no heap

*Files: `making.rb`, `object_room.rb`, `room_search.rb`, `array_room.rb`, `array_pools.rb`,
`array_making.rb`, `row_liveness.rb`.*

**The methods.** There are three, and we use all three.

- **An object that never leaves is only its fields.** RPython calls it [malloc removal][5], and
  says the case is common once small methods are worked into their callers.
- **Things of one shape share a block of slots.** [Automatic pool allocation][26] (first sections
  read) chooses the blocks from the points-to graph. That is our Array pools.
- **Count the holders, and free at none.** [Nim][27] counts by default, removes counts it can prove
  useless, and finds rings of objects by *trial deletion*. Ours does too. Lean's [borrowed
  references][28] (abstract and introduction read) are the next step if counting is ever slow.

[Regions][29] (opening read) were the other road: work out where each value dies, and free whole
blocks there. Its authors' own list of worries includes how a programmer would find where memory is
being kept.

**Judgement: the standard methods, in the right order.** The 19 bugs are mostly not about memory.
They are about whether a part is made once or on every pass, and again at `start_over`. No tool
read here has that problem, because none restarts a program from a chosen point.

### 10. Reading a method once for all its calls

*Files: `methods.rb`, `calls.rb`, `ir/copied_routines.rb`, `ir/pass_estimate.rb`.*

**The method.** Make one copy of a method for each combination of the *kinds* of its arguments,
never of their values. Shed Skin does this, by the *cartesian product algorithm*. Partial
evaluators copy by value, and must then give up on a value that takes too many forms, which the
book calls *generalization* (section 4.4). [Self][30] (opening read) compiled a loop again until
its kinds settled, as our loops do.

**Judgement: weaker, and being mended.** On `main` a method is read again at each call, copied by
value with no limit, which is the case the book warns of. `IR::CopiedRoutines` joins the copies
later, after the time is spent. That is *function merging*: Rocha and others, "Function Merging by
Sequence Alignment" (2019), merge where code is saved, and leave out the routines that run most, by
counts from playing the program. We have no play to count while building, so `IR::PassEstimate`
guesses how often each line runs, with two guesses from Wu and Larus, "Static Branch Frequency and
Program Profile Analysis" (1994): half for a branch, about eight rounds for a loop. The rate a
merge is held to, a pass longer by at most a tenth of what the program gets smaller by, asking
with one round for such a loop and with a thousand as well as with eight, and the rule that each
state of a game is a pass of its own are ours. One copy for each set of argument kinds, the standard method, was
tried and set aside: in the slowest game most of the walks were trials taken back (12), and leaving
those early gained more, with the same bytes and no limit to choose.

### 11. Errors that name the line

*Files: `refused.rb`, `refusal_rewrite.rb`, `refusal_unwalked.rb`, `node_table.rb`.*

Nothing read here describes a method for this. Spinel's warnings name the file, the line and the
name whose type went vague. Ours also print the line as it should be written. **Judgement: our own,
and worth its lines.** It does repeat the compiler's reading of the source, which one shared list
of write syntax would trim.

### 12. What Ruby runs after a line of setup

*File: `below_loop.rb`.*

The question is which statements follow `game_loop` once it comes back. In a language with no
`goto`, that is read from the tree: the rest of each statement list on the way out. A block may be
run again by whoever holds it, so the source alone does not say, and there we ask a line trace.
**Judgement: weaker, and enough.** A full answer needs a graph of every call a block is handed to.
Why traces are avoided is in
[Watching setup](../plain-ruby-compiler/watching-setup.md).

### 13. Walking a line to find out, and again to build it

*Files: `nil_operators.rb` (`asked_open`), `branches.rb` (`test_of_branch`), `loops.rb`
(`known_loop`), `per_frame_verbs.rb` (`undo_to`).*

The right side of `a || b` is walked as if it did nothing but answer. Where it does more, the walk is
taken back and made again inside a branch, so one such call inside another doubles the work at each
level. A parser that tries one rule and then another has the same trouble. Packrat parsing
([Ford, 2002][34]; its page was read, not the paper) keeps each attempt's answer and never makes it
twice.

What a walk of ours gives depends on what is known where it starts, so an answer kept from the trial
does not stand inside the branch. Ours leaves the trial at the first line that decides it, and a
walk taken back has to leave nothing: names, lent variables, starts. **Judgement: our own.** The
known loops still walk their rounds to the end and could be left early the same way.

### 14. A method that calls itself

*Files: `self_calls.rb`, `ir/self_calls.rb`.*

**The method.** A small processor reaches a fixed place much faster than a place on a stack, so
compilers for one give each function's numbers fixed places, and a function that is called again
before it has finished then writes over its own. Microchip's XC8 calls this the *compiled stack*,
and has a [hybrid][35]: a function that is recursive goes on a stack in memory, and every other keeps
its fixed places. [SDCC][36] (section 3.6) does the same for its small targets, where the author marks
such a function `__reentrant`. For a program that calls too deep, [cc65][37] has a check of the
stack an author can turn on, and [RPython][38] puts one in every circle of calls by itself.

**Judgement: standard, with two changes of our own.** Our routines keep their fixed places, and the
calls that can come back are found by the build, as XC8 finds them. The check of the depth is in
each such call. Ours differs in where a call's numbers go:

- They are saved around the inner call, and only those the routine still needs after it. The rest of
  the routine reads its fixed places, at full speed.
- Each number has a list of its own, read at the depth, and not a place in a frame on one stack.
  Every console's build could read a list already, so none needed anything new.
- A number belongs to one routine, as a local belongs to one activation record: the one that sets
  it, or the first walked of those that do. It is saved where that routine is entered again and
  nowhere else, so what another routine writes to it (through a lambda or an object) stays.
- A routine takes its arguments at fixed places, so a call that hands on its own in another order is
  the parallel copy of a compiler's moves between registers: each source that a write would lose is
  copied first.

How deep the calls may go is a sum over the smallest return stack, not a setting.

## Other tools looked at

- **[Sorbet's compiler][31]** calls back into the Ruby interpreter for what it cannot compile. A
  cartridge has none, so its hard cases are not ours.
- **[MicroPython][32]'s** native code compiles most of Python unchanged, and its faster mode asks
  for type hints. Nothing to take.
- **Spinel** compiles whole Ruby programs by the same broad plan, and needs a heap and a collector.
  Its ideas help us and its code would not. Its `fixpoint-convergence.md` is the best account read
  here of what goes wrong when facts can shrink.
- **Constant propagation with conditional branches** ([Wegman and Zadeck][33], abstract only) finds
  constants and dead branches together. Our walk does this by nature, since it never enters a
  branch it knows is not taken.

## What was not read or checked

- The Native Image paper of 2019 could not be fetched. Its abstract and the manual were read.
- Bacon and Rajan's paper on counting could not be fetched. Nim's manual stands in for it.
- Jones, Gomard and Sestoft's book was read only in the sections named. Numba's branch pruning and
  LLVM's MemorySSA were looked at, and nothing here rests on them.
- The llvm-mos wiki's page on its calling convention refused to be fetched. Nothing here rests on it.
- The measurement covers the Advance and small examples. No large game was built for it.
- The experiments of shortlist 3, 4 and 6 have not been tried. Those of 1 and 2 have.

[1]: https://github.com/pypy/pypy/blob/main/rpython/annotator/binaryop.py
[2]: https://pp.ipd.kit.edu/uploads/publikationen/braun13cc.pdf
[3]: https://www.cs.utexas.edu/~novak/jonesgomardsestoft.pdf
[4]: https://www.graalvm.org/latest/reference-manual/native-image/basics/
[5]: https://rpython.readthedocs.io/en/latest/translation.html
[6]: https://github.com/shedskin/shedskin/blob/master/shedskin/contours.py
[7]: https://docs.jax.dev/en/latest/control-flow.html
[8]: https://ziglang.org/documentation/0.13.0/
[9]: https://dlang.org/spec/function.html
[10]: https://terralang.org/getting-started.html
[11]: https://www.cs.cornell.edu/courses/cs711/2005fa/papers/andersen-thesis94.pdf
[12]: https://www.cs.cornell.edu/courses/cs711/2005fa/papers/steensgaard-popl96.pdf
[13]: https://github.com/pypy/pypy/blob/main/rpython/annotator/model.py
[14]: https://github.com/golang/go/blob/master/src/cmd/compile/internal/escape/escape.go
[15]: https://crystal-lang.org/reference/latest/syntax_and_semantics/if_var.html
[16]: https://sorbet.org/docs/flow-sensitive
[17]: https://github.com/ruby/typeprof/blob/master/doc/doc.md
[18]: https://tidsskrift.dk/brics/article/download/19979/17630
[19]: https://github.com/pypy/pypy/blob/main/rpython/rtyper/rpbc.py
[20]: https://users.soe.ucsc.edu/~cormac/papers/pldi93.pdf
[21]: https://github.com/numba/numba/blob/main/numba/core/ssa.py
[22]: https://llvm.org/docs/Passes.html
[23]: https://github.com/pypy/pypy/blob/main/rpython/translator/backendopt/writeanalyze.py
[24]: https://www.di.ens.fr/~cousot/publications.www/CousotCousot-POPL-77-ACM-p238--252-1977.pdf
[25]: https://bernsteinbear.com/assets/img/abcd.pdf
[26]: https://llvm.org/pubs/2005-05-21-PLDI-PoolAlloc.pdf
[27]: https://nim-lang.org/docs/mm.html
[28]: https://arxiv.org/pdf/1908.05647
[29]: https://elsman.com/mlkit/pdf/retro.pdf
[30]: https://bibliography.selflanguage.org/_static/iterative-type-analysis.pdf
[31]: https://sorbet.org/blog/2021/07/30/open-sourcing-sorbet-compiler
[32]: https://docs.micropython.org/en/latest/reference/speed_python.html
[33]: https://www.cs.utexas.edu/~lin/cs380c/wegman.pdf
[34]: https://bford.info/packrat/
[35]: https://onlinedocs.microchip.com/oxy/GUID-BB433107-FD4E-4D28-BB58-9D4A58955B1A-en-US-9/GUID-8EA945CD-3F24-413C-B27F-9CFD067D04AB.html
[36]: https://sdcc.sourceforge.net/doc/sdccman.pdf
[37]: https://cc65.github.io/doc/cc65.html
[38]: https://github.com/pypy/pypy/blob/main/rpython/translator/transform.py
[39]: https://faculty.cc.gatech.edu/~harrold/6340/cs6340_fall2009/Readings/tip94.pdf
