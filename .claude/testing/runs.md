# Running the suite

```bash
rake test:all                                                   # the suite, on every lowering
rake test TEST=test/all/vblank/dsl/test_thing.rb                    # one file, on each lowering that plays it
rake test TEST=test/all/vblank/dsl/test_thing.rb TESTOPTS="--name=/pattern/"  # one test; -n /pat/ trips shell quoting
rake test:lowering:gba                                          # the GBA lowering's run alone (TEST= too)
rake test:lowering:native                                       # the native lowering's runs alone, once per console (TEST= too)
rake test:lowering:native:gbc                                   # the native lowering's run as one console (and js:, ruby:)
CONSOLE=gbc rake test:all                                       # only the runs that play games as one console (any task)
rake test:lowering:js                                           # the JavaScript lowering's run alone (TEST= too)
rake test:lowering:ruby                                         # the Ruby lowering's run alone (TEST= too)
rake test:lowering:gbc                                          # the Game Boy Color lowering's run alone (TEST= too)
rake test:playthroughs                                          # every test in test/lowering/gba/vblank/playthroughs/
rake test:compiler                                              # every test in the ruby_compiler folders, on the interpreter
bundle exec ruby -Itest test/all/vblank/dsl/test_thing.rb           # one file, plain minitest (needs bundle exec)
```

| what changed | what to run |
|---|---|
| the native lowering's C runtime | `rake test:lowering:native` |
| the JavaScript lowering's own code: its printer, its runtime | `rake test:lowering:js` |
| the Ruby lowering's own code: its printer, its runtime | `rake test:lowering:ruby` |
| the statements the computer builds share (`Computer::Lowering`, `Picture`, `Sound`, `Saving`), which the JavaScript and Ruby lowerings print too | `rake test:lowering:native`, `rake test:lowering:js` and `rake test:lowering:ruby` |
| the GBA lowering's own code: the ARM it emits | `rake test:lowering:gba` |
| the Game Boy Color lowering's own code: the SM83 it emits, its runtime, its art | `rake test:lowering:gbc` |
| the plain Ruby compiler, `lib/vblank/ruby_compiler/`, and nothing else | `rake test:compiler` |
| anything every lowering reads: the DSL, the IR, the interpreter, the build checks, the test helpers | `rake test:all` |

Every run checks its output against the interpreter, so a change inside one lowering can break
only that run. The interpreter is the answer key for all of them, so a change to it is never
narrow.

## One whole run on the machine at a time

`rake test:all`, and each lowering's run alone, take one machine-wide lock (`tools/suite_lock.rb`,
the file `~/.cache/vblank/test-suites.lock`) before starting — `rake test:all` once for all its
runs — so a second run waits and says which run, in which checkout, it waits for. A `TEST=` run
does not take it.

Two checkouts (a worktree per piece of work, or two sessions) wait on each other's whole runs by
default. `VBLANK_SUITE_LOCK=checkout` takes a lock of the checkout's own instead, so it goes
ahead beside a run elsewhere; the two share the cores and each takes about twice as long. Two
runs in one checkout still wait. Set it in the environment of a session working in a worktree.
The lowerings' runs inside `rake test:all` go one after the other, each with all the cores.

## A run in Ractors cannot hang the lock

Ruby crashing in a Ractor can print `[BUG]` and never exit, which would hold the lock with nothing
moving. So a run in Ractors is played through `Testing::WatchedRun`: 30 seconds after a crash report
starts, or after 600 seconds with nothing printed, the run is ended by force and fails, naming the
test file and the folder that keeps its last output and, on macOS, a sample of the stuck process.
`rake test:all` goes on to the next lowering's run. The crash itself is a Ruby bug.

## Which runs use Ractors, and which processes

Each run's record says which (`Testing::Lowering::Run#ractors`). The GBA and Super Nintendo runs
play in Ractors, the Super Nintendo's with the roomy heap (`Run#roomy_heap`, handed to that run
alone by `TestTask`; the GBA run's is not measured yet), and
a run in Ractors reports every test that reaches state the whole process shares. The other runs
play in processes and check nothing of the kind, so code only their tests reach can leak between
tests unseen.

A run in Ractors needs `--ractor` in its test options, which this Rakefile's
`RactorSettings.apply` puts there. Without it (`TESTOPTS=--no-ractor`, or a game's suite that never
applies the settings) nothing is checked for shared state, and the run plays as it did before runs
could choose: the GBA run as plain minitest in one process (how one failure is chased), a checked
run such as the Super Nintendo's spread over processes like the others.

Starting programs is no reason to stay in processes. A test in a Ractor can start zig, node or the
program a build makes, many Ractors at once (checked on Ruby 4.0 with `Open3.capture3`,
`IO.popen` and `Process.spawn`), as long as standard output is unbuffered (below). A run moves to
Ractors once its tests pass there and it is measured against processes. YJIT is off in Ractors,
so measure with the run's heap settings too: Ruby's default heap collects so often under many
Ractors that a run can be much slower than in processes, and the roomy heap
(`RactorSettings::ROOMY_HEAP`, a run's `roomy_heap`) closes most of that gap.

A run in processes: `lib/vblank/testing/processes.rb` starts `TEST_PROCESSES` processes (as many as the GBA run has
workers unless told) and hands them one test class at a time, the next to whichever process
asks first. So what a class sets up once for its tests (a long recording in `@@runs ||= ...`) is
made once in the run, and a slow class holds up one process only. Once no class is waiting, a
process that asks takes the back half of the class with the most tests left in another, so a big
class at the end of a run is still spread over processes that would sit idle. Each sends its results back and the run prints one report —
the same totals, failures and skips by reason a single process would. A process that dies under
a test costs that test, reported as an error saying how it died, and a new one takes its place
and the rest of that class. Not threads: a
native test is nearly all Ruby work, and threads take turns at that.

## YJIT is on where it makes a run faster

Measured, YJIT made the native and JavaScript runs faster, the Game Boy Color's slower, and the
GBA run, in Ractors, many times slower. Each run's record says whether it gets YJIT
(`Testing::Lowering::Run#yjit`), a run in Ractors never does, and `Testing::TestTask#yjit?` says
how; a `--yjit` in RUBYOPT does not turn it back on where it is off. It compiles a method after
many more calls than Ruby's own number, as a build does (`Cartridge::BuildYJIT`). Re-measure after a
change to Ruby or to what a run spends its time on.

## The Ractors of a run share one read of a game

Reading a game is the slow part of a test that plays it, so in a run in Ractors the first Ractor
to ask for a build reads it, and each other loads a copy of its own from the file that read is
stored in (`Cartridge::SharedReads`). The settings, console, variant, computer build, ENV and
folder each have a read of their own. A constant or a file that a game block reads, or a value the
test keeps on a Ractor or thread of its own, is not looked at, so a test that builds a different
game passes what differs as a setting. The main Ractor, and a run that is not in Ractors, read for
themselves as before.

- A Ractor that asks for one checked build a second time reads it itself, so a test that changes
  a file the block reads and asks again gets the new answer.
- While one of the library's own settings that change a read is in force (lifted refusals, a
  stand-in image adapter, a pack folder or seed of the test's own, and the rest), the Ractor
  shares nothing and keeps nothing. The list is `Cartridge::ReadOverrides`; a new key kept on a
  thread or Ractor fails `test_read_overrides.rb` until it is listed there.
- A run stopped with ctrl-C or killed leaves its folder in the temporary directory, and the next
  run removes it.

## A console's build is loaded when first asked for

`require "vblank"` loads the Advance's build alone, and each other console's and computer's
build is loaded by the first code that names it (`IR::Autoloads`), so every `vblank` command and
each process of a run starts sooner. Loading one from a Ractor has crashed Ruby, so:

- A run in Ractors (`Testing::RACTOR_RUN`) loads every build, and each console's test player, as
  `vblank/testing` loads, on the main Ractor.
- Any other run loads each when it is first named.
- A Ractor of a test's own, or of an author's after a plain `require "vblank"`, that asks for a
  build nobody has named is told to name it once before the Ractor starts
  (`VBlank::IR::Backends::SNES`). `VBlank.build` asks first, by the console's kit
  (`Console::Kit#load_lowering`), and `Original::RoutineFiles` passes over what is not loaded.
  Another road that names a build inside such a Ractor loads it from there: name it first.
- Code that a game of any console runs does not name another console's constants outright: ask
  `IR::Autoloads.pending?(IR::Backends, :SNES)` first.

## Standard output is unbuffered, so a test in a Ractor can start a program

`vblank/testing` sets `$stdout.sync`; the comment beside it says why. Taken out, a test in a
Ractor that starts a program (ImageMagick, for a game whose art is read from a file) stops as a
deadlock now and then, as the Pac-Man example's tests did.

## The PlayStation run plays under OpenBIOS, and under a Sony BIOS where one is named

Every play on the PlayStation run is under OpenBIOS, which the emulator carries: the program starts
at power-on with no BIOS run. `VBLANK_PS1_BIOS` names a player's own Sony BIOS, dumped from their
console and never in the repository. Only a test that asks plays under it
(`Diagnostics::Emulator.open_ps1(path, bios: Diagnostics::Emulator.ps1_bios)`), so the rest of the
run is the same on a machine with a BIOS file and on one without. `test_ps1_boot.rb` has those
tests; without the setting they skip with `skip_for_machine`.
