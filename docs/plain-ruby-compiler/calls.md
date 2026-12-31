# Calls

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

One scene shows four of the five ways a call can go:

```ruby
scene :play do
  ship.step                  # 1: a method with Ruby source, walked
  draw_rect_at x, y, 2, 2    # 2: a verb, called for real while building
  n = [3, 4].max             # 3: a pure core method on known inputs, answered while building
  hits.push(n + hp)          # 4: any other core method, compiled from the prelude
end                          # 5: a gem's C method is refused
```

```
call --> has Ruby source?        --yes--> 1 walk it
     --> verb or handle method?  --yes--> 2 call it for real
     --> core method, known?     --yes--> 3 answer while building
     --> core method, played?    --yes--> 4 compile from the prelude
     --> no Ruby source, no core --------> 5 refuse with the one error
```

The choice depends on the receiver's real class and the method it reaches. The file the call
is in does not matter.



A call in per-frame code goes one of five ways, chosen by the receiver's real class and the method
it reaches, never by the file it is in:

1. **A method with Ruby source** (a `def`, a `define_method` block, a lambda, a block): walked.
   Its body is per-frame code with `self` the real receiver. The tree comes from the method's
   `source_location` parsed by Prism, cached per file. `attr_reader`, `attr_writer`,
   `attr_accessor`, Struct and Data members, `Forwardable`'s `def_delegator(s)`, `Comparable`'s
   operators and `Struct#==` have no Ruby source and are primitives the compiler knows. A method made
   by `eval` of a string, or by `class_eval` with a string, has no source to read and is refused in
   per-frame code with the one error; `define_method` with a block, in setup, is fine.
2. **A verb or a handle's method** (Builder, `DSL::Value`, a sprite, a list): called for real while
   building, handed played values as the IR handles the verbs already take. This is how IR is made.
3. **A pure core method on known inputs**: called for real while building, and its answer is
   known. `RubyCompiler::CoreEffects` is the table that says which core methods are pure (`+`,
   `Integer#abs`, `Array#size`, `Array#map` with a pure block, `Hash#fetch`, `String#upcase`,
   `Comparable#clamp`, `Math.sqrt` ...). A block handed to one must be pure too, which the walk
   checks.
4. **Any other core method**: compiled, from the prelude ([the prelude and fast paths](prelude-and-fast-paths.md)). This covers a pure method with a
   played input, a method that changes its receiver (`push`, `<<`, `[]=`, `sort!`, `clear`,
   `delete`, `String#<<`, `upcase!`), which is a write of the receiver's place whatever its
   arguments, and a method that draws a random number (`Array#sample`, `shuffle`, `Kernel#rand`, a stood-in
   `Random#rand`), which draws from the game's own random numbers, as `rand` does,
   on every pass.
5. **A method with no Ruby source outside the core** (a gem's C extension): refused with the one
   error, which says to do that work in setup or in a `once` block.

`CoreEffects` takes the place of today's `CallChanges` and `ItemQuestions`: one table, keyed by
class and method, of pure, changes-its-receiver, or draws-a-random-number.

**Tests and loops** mean what Ruby says, with Ruby's truth (only nil and false are false). A test
on a known value compiles one branch; on a played value both, as the game's branch. `while`,
`until`, `loop`, `times`, `upto`, `step`, `each`, `for` over played bounds or a played collection
are loops the game runs; over known ones the build goes round while building, each round written out
with its own known values. A counted walk or a `while` is written out up to 64 rounds, and a longer
count is a loop the game runs with its count known. A known loop with a `break` or `next` under a
played test is the game's loop: the rounds walked are taken back and it is compiled again as one.
Decision: write out at most 64 rounds, since a round that reads a Ruby Array by its index needs the
Array as a table, which is the collections' task; the profile line (`rom.profile`) says which a loop
became.

A `loop do` has no count, and is written out for as many rounds as the build can answer its `break`.
It is not held to 64: left to the game, the objects it picks by the round's number would be picked as
the game plays, which many lines cannot take. But what ends it can be known only to a later reading of
the game, as where an empty Array is found to hold objects. So after 64 rounds, a reading that has
found something for the next one is given up, and the game is read again; a `while` past 64 rounds
inside another loop does the same. Where the loop calls a routine not walked yet, its own routine or
game loop is walked after the others from then on. A `loop do` whose round changed no local the build
knows, and no Hash of its own, is the game's. `break`, `break value`, `next`, `redo`, `return` from a method or a routine,
and `next` and `break` in `game_loop` mean Ruby's jumps. `begin`, `rescue`, `ensure` and `retry`
are compiled for the errors the game raises and for the errors Ruby raises as the game plays (the stop kind, below).

**A method that calls itself.** Walking such a method where it is called would never end, unless a number the build
knows ends it, and then it is walked out, a copy for each depth. Where the walk comes to a method it is already in,
handed the same known things, it stops, and the game is read again knowing that method calls itself
(`SelfCallingMethods`). Its body is then one routine, which takes what it is handed in variables and gives its answer in
one more. Before any console sees the program, `IR::SelfCalls` goes over every routine that can come back to itself, a
`func` of the game's too. A routine's numbers are at fixed places, so around each call that can come back it puts the
numbers the routine still needs in lists, a list for each number read at the depth of the calls, and takes them back
after. Only a call's own numbers are put away: a field or a game variable is one number for every call, as in Ruby.
Each local belongs to one routine and is put away only where that routine is entered again, whoever makes the call.
So the fields of an object handed down, and a local that a handed lambda changes from another routine's calls, keep
what was written to them. The finished program tells which routine that is: the one that sets the local, or, where
several do, the one whose walk started first, since a lambda's routine is walked from inside the local's own.
The variables a routine takes its arguments in are written by every call, so the routine copies from them what it
reads, an object's number and each field of a small value included.
A call that hands on what it took in another order (`go(w, q)` in `go(q, w)`) copies first what a write would lose.

The depth is at most 64, on every console: a game must not stop on one and play on another. It is what the smallest
return stack holds, the Game Boy Color's, less a quarter for the rest of a game (`GBC::Memory::DEEPEST_CALLS`). A call
past it stops the game, naming the line. Five things are refused: an Array or a Hash that a call makes and reads after
the inner call, since there is one of it for every call; an answer that is an object, an Array or a Hash, since the
variable an answer comes back in is made to hold a number before the body is walked; a wait for the frame inside such a
method, since the builds for a computer keep one place for where each routine is waiting; such methods run by a timer
or a row bend and by the game both, since either could run in the middle of putting numbers away; and a call of the method from
inside the block of `once_a_frame`, `each_pass` or `inside`, since a call that comes back would open the block again
inside itself. An object, or nil beside a number, is a call's own as any local is: its fields and its flag for nil are
put away with the rest.

**A method handed many known numbers** (in each round of a loop written out, say) is walked once for each, so its
numbers are all worked out in Ruby, and then the routines that came out alike are made one. Where two differ only in
numbers written in places a variable can stand, or in the names of the variables each made for itself, one routine
takes those as variables set before each call (`IR::CopiedRoutines`, the shortcut `copied_routines_merged`). The
copies with their numbers written in are the quicker code and the bigger program, and the two are weighed at one rate:
no pass may get longer by more than a tenth of what the program gets smaller by, each as a share of the whole, by an
estimate from the program's lines (`IR::PassEstimate`). The console's description gives how much longer a line is
where it reads a number from a variable. A loop whose rounds are worked out as the game plays is taken to go round
once, eight times and a thousand times, and a merge must hold for each. So the many copies of a long method are one
routine though most of a pass goes to them, and two copies of a loop that reads its number in every round are two.
Each state of a game is held to that by its own length. A copy that differs in anything else (a picture, a color, a
list, a multiplier, the shape of its lines) keeps a routine of its own, and so does a routine that can reach itself by
calls. `IR::RoutineFlows` works out which variables' numbers go into a routine or come out of it, and those are copied
around the call. The numbers handed over take work memory, so a game that keeps too much for its console is built once
more with every copy kept (`VBlank.build`), and where that one fits it is the game's cartridge.

**Errors.** Ruby raises an error as a line runs, and so does the game. A `raise`, and an error
Ruby itself would raise (a method on nil, `sort!` on Structs with no `<=>`, a write to a frozen
Struct, a `Rational` from a negative power), is compiled as a **stop**: on the pass the line runs,
the game stops with the error's message and line, on every lowering. The build stops instead only
when the error is on every path from power-on (it is in setup, or it runs on the first pass under
no test the game makes), since then no play of the game avoids it. An error on a path that may run
is a build warning naming the line, so it is not first met on a console.

`stop` is a new IR kind: a message number, which the build keeps the text for, the way a `log`
line's is kept. Each lowering ends the game there and makes the message readable (the
interpreter raises `IR::ProgramError` with it; the C, JavaScript and Ruby builds print it; each
console halts with the number where its reader finds it). It is added by the epic's third task, on
every lowering, and goes in the conformance fixture. The old full-list stop is
now one use of it.

**Pattern matching**, multiple assignment, splats, keyword arguments, `defined?`, `__method__`,
`instance_variable_get` and `send` with a known name mean what Ruby says. Reflection with a played
name is refused.

