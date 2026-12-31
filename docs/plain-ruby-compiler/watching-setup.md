# Watching setup without slowing Ruby down

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

A build runs a game's setup as ordinary Ruby and watches it run. It watches with `TracePoint`,
Ruby's own way to be told "a line starts here" or "a method was called". This page says what that
costs, what was tried in its place, and what is left.

**The short answer.** Most of the cost is gone and most of the traces are still here. What hurt was
two habits, not tracing itself: a trace over the whole process, and setting a trace again on every
round of a build. Most games now do neither. With YJIT turned on as well, three large ports build in
22, 48 and 55% fewer processor cycles than with no YJIT. The last of them, Wolfenstein 3D, turned
YJIT on itself, which had slowed its build down, and against that it saves 62%. No C extension was
needed. A line or call hook made in C goes through the same door in Ruby and does the same harm.

Everything here was measured on Ruby 4.1.0-preview2, on an Apple computer, but for the part on ZJIT,
which was measured again on 4.1.0. Build times are given in
processor cycles where they can be, as seconds change with what else the machine is doing.
Ruby's source was read at commit `30054fe83a`. The words to know:

- **YJIT** is Ruby's compiler of hot methods to machine code. It is off unless asked for. **ZJIT**
  is a newer one, told of in a section of its own.
- An **event** is what a trace asks for: `:line`, `:call`, `:c_call` (a call of a method written in
  C), `:b_call` (a block starts) and so on.
- A trace is **targeted** when it is set on one method or block: `trace.enable(target: block)`.
  Without a target it covers the whole process. `target_thread:` narrows who is told, and not what
  is slowed.

## Why setup is watched

Setup is plain Ruby, and the build has to know things about it that its result does not show. Did a
line run after `game_loop` came back? Which part of the game was open when this object was made? Did
a setup line call something that changes while the game plays? The answers become the game's code or
an error that names the line, so a wrong one is a wrong game.

## What a trace does to Ruby

**A trace over the whole process marks every method, for good.** The first time a kind of event is
asked for with no target, Ruby rewrites the instructions of every method it holds into marked ones
(`update_global_event_hooks` in `vm_trace.c`, `rb_iseq_trace_set_all` in `iseq.c`). Files loaded
later are marked too. Ending the trace leaves the marks: the code that would remove them is there,
switched off, with the comment "do not disable trace because of performance problem (re-enable
overhead)" (`vm_trace` in `vm_insnhelper.c`).

**YJIT compiles marked code badly.** It has no code of its own for a marked instruction, so it hands
each one back to the interpreter (`gen_single_block` in `yjit/src/codegen.rs`). One `:line` trace,
set and ended, makes a small loop run two to three times slower for the rest of the process. The
interpreter pays too, though less: at each mark it looks for a listener. A large game built with no
YJIT took 11% fewer cycles once nothing had marked it.

**Setting any trace throws away all compiled code.** A targeted trace marks only its target, but it
still discards everything YJIT has made (`rb_tracepoint_enable_for_target` calls
`rb_yjit_tracing_invalidate_all`). Ending one discards nothing. While `:c_call` or `:c_return` is on
for the whole process, YJIT compiles no call of a method written in C.

| One trace, set and then ended | The loop afterwards, with YJIT |
|---|---|
| targeted, any event | as before |
| `:line`, whole process | 3.4 times slower |
| `:call` | 2.6 times slower |
| `:return` | 1.4 times slower |
| `:b_call` | 3.7 times slower |
| `:c_call` | 4.4 times slower |
| `:c_return` | 3.5 times slower |
| allocation tracing | as before |

The loop is a small one made to show the harm. A real build feels less of it.

**On macOS, YJIT also pays for all its old code each time it compiles.** After each piece it asks
the system to protect its whole code region again (`mark_all_executable` in
`yjit/src/virtualmem.rs`). The region is grown a page at a time and macOS keeps each page as an
entry of its own, so the call takes longer the more there is. This has nothing to do with traces,
but it decides how YJIT must be turned on: see "How often a method must run" below. Windows was
given a way round it in September 2026 (`0701dfd2e9`). Linux was not measured.

## The watches

Each row says where the watch's trace was set before this work and where it is set now, with how
many events it took. "Process" is a trace over the whole process, the harmful kind. The counts are
for one build of a large game, a port of Pokemon Pinball, but for number 8, which is from the port
of Wolfenstein 3D.

| | Watch | The question | Before | Now |
|---|---|---|---|---|
| 1 | `BelowLoop` | Does a line run once the loop came back? | Process: 1,096 | The source: 0 |
| 2 | `SetupParts`, `name = call { }` | Did the line make it? | Process: 36.6 M | When asked: 0 |
| 3 | `SetupParts`, one line | Which statement made this call? | Process: 0 | Process: 0 |
| 4 | `SeedWatch` | Does setup seed `rand`? | Process: 0 | No trace |
| 5 | `SetupParts`, line by line | What do locals hold here? | The block: 1,070 | Same, set once |
| 6 | `PerFrameVerbs` | What are the block's variables? | The block: 55 | Same, set once |
| 7 | `ReadingVerbs`, scenes | What does `initialize` begin with? | Each one: 40 | Same, set once |
| 8 | `KeptPlaces`, `ReadingVerbs` | What does the caller hold? | Process: 689 | Caller: 1.7 M |
| 9 | `SetupWatch` | Does a `once` block read what is played? | Process: 0 | Its methods: 0 |
| 10 | `MachineReads` | Does unpacking ask the machine? | Process: 25 | Methods in front: 0 |
| 11 | `OutsideState`, `InitializeWatch` | A fallback, where a wrapper fails | Both: 0 | Both: 0 |

A count of 0 means the game has no such line. Number 10 runs only in a build that compiles the
unpacking. Numbers 1, 2, 8 and 9 still set a trace over the whole process in the games that need one:
"What was done" says which. M is a million. Number 8 now counts lines of the calling methods, many
more events than before, and they cost a build of 140 s about 0.6 s. A trace over the whole process
costs far more by its marks than by its events.

So a build of Pinball, Mean Bean Machine or Wolfenstein 3D now sets no trace over the whole process.

Can each be answered with no trace, or with a narrow one?

- **1, below the loop: yes, for most games.** The source shows it.
- **2, the object's line: only where something asks.** Most games never need the answer.
- **3, statements in one line:** not tried.
- **4, `srand`: yes.** A method of VBlank's stands in front of `Kernel.srand` and `Random.srand`,
  and refuses while setup runs. It was a trace, set where a file of the game named `srand` or
  called `load` or `autoload`, and a large game with such a call built in three times the
  instructions.
- **5, line by line: no.** It needs the values at that moment, but its trace is a narrow one.
- **6, the block's variables:** a call could be written into the block. The trace is narrow.
- **7, scenes:** a module placed in front of `initialize` could tell. The trace is narrow.
- **8, the caller's variables: yes.** A trace on that one method will do, or a debug inspector.
- **9, a `once` block: a narrow one, for most.** It must see each call, and the build has already
  read which methods the block should call. Where that reading can be wrong, no.
- **10, unpacking: yes, for most builds.** It asks about `ENV` and some thirty methods of Ruby's, so
  methods of VBlank's stand in front of each while the build works a call out, and stop it.
- **11, the fallbacks:** already the rare case.

Two of these need to see every event, because they stop the build at the first bad one: 1 and 9.
The rest need one moment: a method's start, or one line.

## What was done

**The loop's watch asks the source first.** Every game set a process-wide `:line` trace when it
reached `game_loop`. `BelowLoop` now reads the statements after the loop from the file. Where each
call on the way out is a plain statement, Ruby can only go on with those. The trace is set when the
loop is inside a block or a loop, when something other than `func` or `scene` follows, or when the
game wrote its own `func` or `scene`.

**The watch on a `once` is set on the methods it can call.** Before a `once` runs, `OnceAllowList`
reads every line it can reach, and refuses one with a call it cannot follow to one `def`. So the
build has a list of the methods that can run, and `SetupWatch` sets its trace on those. The blocks
written in the `once` itself are new each time it runs, and a trace on one throws away what YJIT has
compiled. So a call that tells of the block's start is put into its text, and no `once` has a trace of
its own.

The list can be wrong, because the reading guesses the class of a value, and a call on a value of
another class can run another method. These are the guesses it makes, and with each the trace goes
over the whole process, as before, where the guess can matter:

- **An item of a list that never changes is a plain thing of its class.** One item can have a method
  of its own (`def LAMP.frames`), and then the build watches everything.
- **A String is like any other.** Ruby's own code compares and joins Strings, and one String can have a
  method of its own (`def TITLE.==(other)`). Then the build watches everything.
- **A value is not nil, and `true` stands for both `true` and `false`.** An item past the end of a list
  is nil, and an Integer can be a Float. That matters only where the game gave one of Ruby's own
  classes a method, of a name that the `once` calls or that Ruby calls by itself (`to_s`, `<=>`,
  `==`, `size`). Only such a name counts: a game or a gem may give nil other methods.
- **A constant stays what it was when it was read.** One that the game's `const_missing` works out is
  worked out again as the `once` runs.

Three more cases need the whole process, because no line that was read shows what must be watched: the
`once` asks one of VBlank's verbs, whose code may call the game's; it makes, at any depth, an object of a
class the game also makes as it plays; or it may read a field that another `||=` sets, which a reader
written in C can do. A `once` with a block written in the text of a heredoc needs it too: that text is
on the lines below, where no call is put.

**A trace on the game's own code is set once a build.** A build runs the game's block again until it
finds nothing new, and each round set the same traces. `KeptTraces` sets each once and gives it a
new block to call each round. A large game went from 45 discards of YJIT's code to 11.

**The line that makes an object is watched once something asks about it.** The build needs to know
whether `ball = balls.find { ... }` made its object only in a game that calls `start_over` or keeps
a part, and there only for an object the game changes. So the first round watches no such line, and
`SetupParts` notes each local it was asked about. Where the game also puts a part back, the next
round watches those lines and no others. A build runs several rounds anyway, so this rarely adds
one, and the hints a build keeps say which lines to watch, so the next build starts with them. In
Pinball the 36 million events came from one line, which unpacks the music, and nothing asks about
it.

**An object that no name of its own holds asks more.** The line `list = [boss, Pt.new]` made one of the
two, and `list << Pt.new` or `box.pt = Pt.new` made one on a line of its own. Where the line of the name
made the object, as in `list = [Pt.new]`, or `hero = Hero.new` for what its `initialize` makes, only
that line is watched.
Otherwise the next round notes what each statement of the game block makes, and the object is in the part
open on the one that made it (`SetupParts#item_owners`). That watch sees every call of setup, so it
costs as much as setup makes calls, a large table's too. A statement that declares code of the game's
(`game_loop`, `scene Title`, `title = scene Title`) is left out, since the build compiles inside it.

**One case watches nothing, for its cost.** In a game with one `part` line, an object of the game's
made below it, by a line that is not watched for its own (inside an `if`), gives its part to what it
holds. A watch of every line there costs a large game minutes. An object made above the `part` line
and then given to that object is not seen, and goes back with it.

A shorter rule was tried first and was wrong: that no line above the first `part` line need be
watched. A scene is a part too, with no `part` line to look for, and an object found above the line
may still not have been made there. A game then built with an object that `start_over` did not put
back, and nothing said so. What a line of setup did cannot be worked out from where it stands.

**The caller's variables are waited for in the caller alone.** When a game hands `keep` a number,
the build reads the line once Ruby is back in the method that made the call. The stack names that
method, as `Game::Files#declare`. `CallerCode` finds it by that name, checks its file and lines, and
the trace goes on it. Where the name leads nowhere (a method of one object, or a class with no
name), the trace is still over the whole process.

**YJIT is turned on for building**, by `vblank build` and `vblank run`, with its own number.

| Built from nothing | Before | After | Cycles saved | In seconds |
|---|---|---|---|---|
| Mean Bean Machine | 62 | 48 | 22% | 20 to 16 |
| Pokemon Pinball | 1,285 | 668 | 48% | 403 to 213 |
| Wolfenstein 3D, against no YJIT | 966 | 437 | 55% | 318 to 140 |
| Wolfenstein 3D, against its own YJIT at 30 | 1,145 | 437 | 62% | 375 to 140 |
| The 163 example cartridges, in one process | 126 | 116 | 8% | 40 to 37 |
| Pong, Breakout, sparks, each | 7 | 7 | none | 2 to 2 |

Billions of processor cycles and processor seconds, each the mean of two to eight builds. "Before"
is with no YJIT, which is how a build ran, but where the row says otherwise. How busy the machine
was moved single builds by a tenth: Mean Bean Machine saved 27% in one series and 19% in another,
and 25% of its instructions in both. A second build of Mean Bean Machine, with its hints kept, saves
19%. Three files of tests on the JavaScript run save 14 to 24%. Every cartridge is the same, byte
for byte.

How much each piece gave, on Mean Bean Machine at 3,000 calls: YJIT alone made the build slower
(22.6 s to 25.5 s). With the loop's trace gone too it was still no faster (26 s). With each trace
set once as well it took 16.3 s. So the pieces work only together.

**The unpacking's watch stands in front of the things it asks about.** A call of an unpacking
routine that the build works out by running it in Ruby must not read this machine: an environment
variable, what a Ractor keeps, whether the build is a shell's, the home or the working folder, the
clock, the date or the time zone, a random number, what a program prints, or anything a Thread or a
Ractor it starts reads. It was a trace of every call over the whole process. It was set only a few
times, in a build that compiles the unpacking, and every later reading of the game then ran on marked
methods. Now an empty module is put in front of `ENV` and of each class in the table
`MachineReads::ASKING` as `MachineReads` is loaded. While a call is watched, the modules hold a method
for each name `ENV`'s own singleton class defines then and for each the table lists, and each stops
the call. `Original.copies_hidden?` asks for itself.

A method in front is handed the arguments, so `File.expand_path` of a full path or from the game's own
file, and `Time.at` with a zone, go on. A Ractor's store is stopped only where a line of the game reads
or writes it, as Ruby's YAML library and VBlank keep things of their own there. The stop is noted as
well as raised, so a game's `rescue Exception`, which takes the raise, cannot take the note. For a call
on an object the routine made, the build refuses it by the note. For a call whose answer the build
would keep, the build keeps none, and the walk of the method refuses it in the walk's own words.

A watched call makes a few hundred more objects than it did for `ENV` and `Ractor` alone, where a
small game with a data pack makes 250,000 to build. YJIT throws away nothing it compiled. A method in
front of `Time.new` did make it throw away every call of a `new`, as Time shares that method with every
class, so the one in front is of Time's `initialize`.

The names `ENV` takes from elsewhere get no method. Enumerable's read through `each`, and Object's
and Kernel's read no variable. A method that hides one of Object's, even for a moment, makes YJIT
compile again much of what it had compiled: with all of `ENV`'s in front, those of Object's among
them, a build of Pinball took 4% more instructions than with none, and with `ENV`'s own alone it took
the same. The table does list Kernel's `system`, `spawn`, `exec` and backtick, which few builds call.

The methods are there only while a call is watched. A method that stays in front breaks
`alias_method`, which minitest's `stub` uses: the alias calls `super`, finds the new method, and
calls itself for ever. An empty module has no method to alias and no line in an error's backtrace.

The trace is still used where the methods can miss a read: in a Ractor other than the main one, as
Ruby lets no Ractor change a module another made; where `ENV` has other modules than it had as VBlank
loaded, as after `ENV.extend`, or something was put in front of `Ractor`; where a Method or an
UnboundMethod of `ENV`'s is held, which runs Ruby's own method; and where the constant `ENV` names another object. A walk of
the heap finds the two kinds of method. The modules that `vblank build` puts in front, to note what a
build reads, call `super`, and do not count. A trace costs the whole process: one set in another
Ractor slows the main Ractor too, several times over. So the log says when one is used, and why. The
comment on `MachineReads` names what neither way sees. `UnseenHook` was not used: it is put on one
object as a build finds it, and stays there.

### How often a method must run

YJIT compiles a method after 30 calls, or after 120 in a program as large as ours. That is right for
a server that runs for days. A build runs for seconds, and the marks used to hide the cost. With
them gone, the usual number makes a small game build two to three times slower on macOS, since most
of what it compiles is hardly used again.

| Calls before compiling | Mean Bean Machine | Pong |
|---|---|---|
| No YJIT | 65 to 69 | 7.1 |
| 30, Ruby's own | not run | 22 |
| 10,000 | 48 to 50 | 9.9 |
| 30,000 | 48 to 49 | 6.9 |
| 100,000 | 51 to 53 | 7.0 |

Billions of cycles, three builds each. Pong is its two cartridges in one process; one cartridge
alone takes 5.5 without YJIT and 10.9 at 30. In an earlier series in seconds, 300 to 3,000 calls
gave 16 to 17 s on the large game against 14.5 at 30,000. So the large game has a wide flat bottom,
and a small one needs a high number. `BuildYJIT::CALL_THRESHOLD` is 30,000: the high end of the flat
bottom.

A game that builds itself from a Rakefile or a script calls
`VBlank::Cartridge::BuildYJIT.enable` before `build_rom` (`write_if_main` does it). Ruby takes the number from inside the
process (`RubyVM::YJIT.enable(call_threshold:)`) as long as YJIT is still off. Test processes are
given it on their command line.

**Where YJIT is on already, the number cannot change.** Many people set `RUBY_YJIT_ENABLE=1` in
their shell, and every Ruby then starts with YJIT at 30. `vblank build` and `vblank run` start
themselves again in that case, with YJIT off, before they load anything, and turn it on with the
right number. The process that builds for the window of `vblank run` is always started with it off.
A build from a Rakefile or a script cannot do this, so there it is for the person to run it with
`ruby --disable-yjit`. A game that calls `RubyVM::YJIT.enable` before it builds has the same
trouble.

A person who asks for a build with no YJIT gets one: `RUBY_YJIT_ENABLE=0`, or `--disable-yjit` or
`--disable=jit` in `RUBYOPT`, or `vblank run --no-yjit`, which the process that builds is told too.
The game still plays with YJIT: a script or a tape loses it only by `--no-yjit`, and a shell check
or a film of a shell only by `RUBY_YJIT_ENABLE=0`. A check or a film that plays a game as Ruby wants
the low number, so it builds first and turns YJIT on afterwards.

## Watching from outside

Many tools watch a running Ruby program and cost it little. They fall into two groups.

**Samplers look now and then.** [rbspy][1] reads another process's memory. [stackprof][2],
[Vernier][3] and [pf2][4] wake on a timer and copy the call stack. `perf` reads the processor's own
counters and uses YJIT's map to name the code. None touches the event path, so YJIT is unharmed. But
a sampler sees some moments and misses most. It can say where a build spends its time. It cannot say
that a line never ran. We have one already: `SetupNotice` reads the backtrace every ten seconds, to
say that a build is still going.

**Hooks see every event of one kind.** Which kind decides the cost:

| Observer | What YJIT loses | Which of our questions |
|---|---|---|
| Line or call hook made in C | The same as with TracePoint | All, for no gain |
| Debug inspector | Only the methods whose variables are read | 8, at once |
| Object-made event | Nothing | 2, in part |
| Garbage collection events | Nothing | None |
| DTrace and USDT probes for methods | They fire only from marked code | None |
| eBPF on Ruby's own C functions | Nothing | None found |

In Ruby's C interface these are `rb_add_event_hook` and `rb_tracepoint_new`,
`rb_debug_inspector_open`, and `RUBY_INTERNAL_EVENT_NEWOBJ`.

DTrace is worth a word, as it looks like the answer. Ruby's `method-entry` probe is fired by the
code that runs a marked instruction, so it needs the marks we want rid of (`vm_dtrace`, called from
`vm_trace_hook`).

**Two were built and measured** as a small C extension, with YJIT on:

| | Each | YJIT's code discarded | The loop before and after |
|---|---|---|---|
| Debug inspector, a caller's variables | 3.1 to 3.6 µs | 0 times | 0.012 s, 0.012 s |
| Object-made event, 500,000 objects | 0.050 µs, against 0.036 to 0.049 | 0 times | no change |
| Line trace made in C | | 1 time | 0.012 s, 0.075 to 0.092 s |

So an extension could answer two of our questions well: the caller's variables, and which objects a
line made. It cannot answer "did any line run", since only the event path sees every line. To see
each line without it, a tool would have to put its own call in the code, which needs no C at all
(next section).

It is not worth its price today. VBlank's framework is pure Ruby and a game builds with no C
compiler. An extension would need one on macOS, Linux and Windows, or the trace kept as a second
way, and the two would have to agree. The traces it would replace are the rare ones.

## The other ways, and why not

- **Finish tracing before YJIT is turned on.** The marks stay after the trace, so YJIT would start
  on marked code. This helps only with targeted traces, and those no longer cost much.
- **Trace in a child process.** The marks would die with it. But setup makes the live objects the
  build goes on with, and they cannot be sent back. It would mean running setup twice. A Ractor
  does not help: the marks are on methods, which all Ractors share.
- **Write calls into the game's code as it loads.** This is the best way to see every line. A call
  before each statement took 0.20 s where the plain loop took 0.09 and a targeted line trace 0.46,
  for 18 million lines. It must keep line numbers, `__method__`, `binding`, backtraces and
  refinements right, in every file of the game's, and it does not see the library's or a gem's
  methods. It is the next thing to try if a common game is ever left with a process-wide trace.
- **Wrap the methods asked about.** `InitializeWatch` and `OutsideState` do this, with the trace
  behind them. It works where the methods are known beforehand.
- **Freeze things and catch the error.** It finds writes. Our questions are about calls and lines.

### What other tools do

| Tool | How it watches | Where |
|---|---|---|
| [byebug][5] | `rb_tracepoint_new` over line, call and return events | `byebug.c` 502 |
| [debug][6] | TracePoint; a line breakpoint is targeted at its method | `breakpoint.rb` 241 |
| Datadog's [live probes][7] | A line probe is targeted; a method's prepends | `instrumenter.rb` |
| Datadog's [test coverage][12] | A line hook made in C | `datadog_cov.c` 443 |
| [Zeitwerk][8] | `Module#const_added`; TracePoint before Ruby had it | `core_ext/module.rb` 5 |
| [rspec-mocks][9] | Replaces the method on the object, or prepends | `method_double.rb` 72, 239 |
| [Sorbet][10] | TracePoint, only in the tool that writes type files | `tracer.rb` 127 |
| Ruby's `coverage` | Counts lines, in files loaded later | `thread.c`, `rb_resume_coverages` |
| Rails' reloader | Compares the times files were changed | `file_update_checker.rb` |

The line numbers are from the sources as they were in December 2026: byebug at `25476b1`, debug at
`c455a2f`, dd-trace-rb at `e3bb41f` (line probes at 514, method probes at 335), datadog-ci-rb
at `3312118`, Zeitwerk at `7e6dc10`, rspec at `ff6bf30` and Sorbet at `bec1a3b`. The samplers above
were read at rbspy `844a297`, stackprof `804add8`, Vernier `4e2493d` and pf2 `b3917ef`.

The pattern agrees with ours: a hook of its own where Ruby has one, a target where it does not, and
the whole process only for a debugger or a tool run by hand.

Python met the same problem and changed the language. [PEP 669][11] (`sys.monitoring`, Python 3.12)
sets events on one piece of code, and a callback can turn off the place that called it. With no
events active the program runs at full speed.

## ZJIT, Ruby's newer compiler

**On Ruby 4.1.0 a build is still quicker with YJIT.** ZJIT changed much between the last preview and
the release. Building one game, checkers, for two consoles took, in processor seconds:

| | No JIT | ZJIT, its own number | ZJIT, 30,000 | YJIT, 30,000 |
|---|---|---|---|---|
| 4.1.0-preview2 | 10.1 | 146.6 | 26.1 | 8.0 |
| 4.1.0 | 10.0 | 13.0 | 8.9 | 8.0 |

The rest of this part is what was found in the preview, and why it was so slow there. The release's
source was not read again.

- **A trace throws its code away too.** `rb_zjit_tracing_invalidate_all` is called at the same two
  places as YJIT's.
- **The marks stop it too, for good.** It can read a marked instruction, and it does compile the
  method. The code then leaves for the interpreter: in the small loop, once at each block call,
  eight million times where it was none before. A method first run after the trace was as slow as
  with no JIT.
- **It protects its whole code region again after each method**, like YJIT (`mark_all_executable` in
  `zjit/src/virtualmem.rs`). At 10,000 calls, 57 of the 86 seconds below were the system's own work
  and not Ruby's, which fits that.

With the marks avoided, each was measured once, in processor seconds:

| | No JIT | ZJIT, 30 calls | ZJIT, 10,000 | ZJIT, 100,000 | YJIT, 30,000 |
|---|---|---|---|---|---|
| Mean Bean Machine | 21 | 235 | 86 | 21 | 15 |
| The 157 example cartridges | 40 | not run | not run | 46 | 39 |

So with the marks gone, what is left is the cost of compiling, and ZJIT wins back almost nothing.
The builds stay with YJIT.

## What is left

- **A line `name = call { ... }` that something asks about** is still watched over the whole
  process: a game that puts a part back, and changes an object such a line gave it.
- **A game that turns YJIT on itself** gets Ruby's 30, and so does a build from a script where
  the shell sets `RUBY_YJIT_ENABLE=1`. Such a game gains more by calling
  `VBlank::Cartridge::BuildYJIT.enable`: Wolfenstein 3D took 165 s with its own number and 140
  with ours.
- **The Game Boy Color test run plays with YJIT off**, as it was slower with it. That was measured
  with the marks and at 30 calls, so it is worth measuring again.

## What would change this answer

Any one of these, in Ruby:

1. **The marks come off when the last trace ends.** Then a short trace over the whole process would
   cost only while it is on. Ruby's newest code still kept them on 24 December 2026.
2. **A targeted trace discards only its target's compiled code.**
3. **YJIT compiles a marked instruction whose event nobody listens for as if it had no mark.**

Each time VBlank moves to a new Ruby, run the first program below. If the two numbers are alike, the
traces can go back to being simple.

### Two small programs

Both show a fault with Ruby alone, for its developers.

**An ended trace leaves YJIT slow.** Run it with `ruby --yjit`. The second number should be close to
the first. It was 0.049 s before and 0.122 s after. With no YJIT it was 0.111 s and 0.101 s.

```ruby
def work = 2_000_000.times { |i| (i * 3) ^ (i >> 1) }

def seconds
  started = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
  work
  Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - started
end

2.times { seconds }
puts format("before the trace   %.3f s", seconds)
TracePoint.new(:line) {}.enable { nil } # on, and off again
2.times { seconds }
puts format("after it ended     %.3f s", seconds)
```

**On macOS, compiling gets slower the more is compiled.** Run it with `ruby --yjit`. The time for a
block should stay level. It went from about 20 µs with 4 MB of code to about 150 µs with 33 MB.

```ruby
made = 0
8.times do
  before = RubyVM::YJIT.runtime_stats
  1000.times do
    made += 1
    eval("def m#{made}(a, b) = (a > b ? a - b : b - a) + (a * b) + [a, b].max + a.to_s.size")
    40.times { |i| __send__(:"m#{made}", i, 20) }
  end
  after = RubyVM::YJIT.runtime_stats
  blocks = after[:compiled_block_count] - before[:compiled_block_count]
  spent = (after[:compile_time_ns] - before[:compile_time_ns]) / 1000.0
  puts format("region %5.1f MB   %5.1f microseconds a block",
              after[:code_region_size] / 1048576.0, spent / blocks)
end
```

## What was not checked

- **Linux and Windows.** Every number is from macOS. The marks and the discards are in code shared
  by all three. The growing cost of compiling was measured on macOS alone.
- The eBPF and `perf` rows rest on reading Ruby's source. Neither runs on macOS.

[1]: https://github.com/rbspy/rbspy
[2]: https://github.com/tmm1/stackprof
[3]: https://github.com/jhawthorn/vernier
[4]: https://github.com/osyoyu/pf2
[5]: https://github.com/deivid-rodriguez/byebug
[6]: https://github.com/ruby/debug
[7]: https://github.com/DataDog/dd-trace-rb
[8]: https://github.com/fxn/zeitwerk
[9]: https://github.com/rspec/rspec
[10]: https://github.com/sorbet/sorbet
[11]: https://peps.python.org/pep-0669/
[12]: https://github.com/DataDog/datadog-ci-rb
