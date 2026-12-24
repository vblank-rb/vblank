# The shortcuts, and turning each off

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

The compiler asks one object whether a proof holds:

```ruby
shortcuts.proved(:not_nil) { proof }
```

Run the written tests with a shortcut off:

```
rake test:compiler PLAIN=1             # every shortcut whose plain form builds all the tests' games
rake test:compiler PLAIN=not_nil,place_checks
```



The compiler takes a shortcut wherever it can prove one: it works an answer out while building, drops a test it knows
cannot fail, keeps a part by value, makes an Array a table. Each is one entry of `RubyCompiler::Shortcuts` (the list is
a comment on that class and is read from it by its tests). Off, a shortcut builds the plain form, which is right with no
proof. One object holds the switches, and the compiler asks it (`shortcuts.proved(:name) { proof }`), so no flag is
spread through the code.

| shortcut | off, the build does this instead |
|---|---|
| `branches_not_taken` | walks both sides of a test on a known value |
| `not_nil` | tests a value that may be nil at each use |
| `class_narrowing` | branches on each object a place may hold |
| `parts_by_value` | gives every object a slot in its class's room |
| `known_once_part` | makes a `once` part as the game plays, behind a flag |
| `array_tables` | keeps an Array no line changes as a list the game keeps |
| `row_reuse` | gives every Array made a row of its own |
| `copies_left_out` | copies a played value where Ruby read it |
| `copies_dropped` | keeps every variable the compiler made, none sharing a slot |
| `copied_routines_merged` | keeps a routine for each set of numbers a method was built with |
| `library_fields_unsearched` | searches the game's objects for a path to a library object whose field a walked method reads |
| `narrow_tables` | keeps every table entry as a signed word |
| `place_checks` | tests a place against the Array's size before use |
| `loop_places` | tests a read at a `repeat`'s number like any place |
| `replaced_arrays` | gives an Array a name is given in place of another a row that no variable holds, found as the game plays |
| `item_against_variable` | keeps a flag for nil on an Array item read only to be compared with a variable's number |
| `floors_of_nonnegatives` | keeps the remainder taken off before every divide of a played number |
| `sizes_in_flow` | checks at every push that the Array is not full, at every read of an end that it is not empty, and at every place that it is in the Array, even where the lines above answered it (`IR::KnownSizes`, which only leaves a check out and changes nothing else) |
| `ends_in_order_over_the_run` | keeps the check that a clamp's floor is not above its ceiling, and every stop under a test, even where the range each number stays in over the whole run rules the test out (`IR::KnownSizes` with `IR::Backends::NumberRanges`) |

Not switchable, since a kind must be known to build at all: a literal, Symbol, constant or part of setup is the real
Ruby object (`literals_are_known`); a core method on known values has one answer (`known_answers`); a value's kind
decides how wide it is kept (`kinds_decide_widths`); and a loop over a known count is written out
(`known_loops_written_out`).

`VBLANK_PLAIN` names the shortcuts that are off: a comma list of names, or `1` for every shortcut whose plain form builds
all the tests' games. `rake test:compiler PLAIN=1` runs the written tests that way, and `PLAIN=name,name` turns off
those alone. It is run by hand, not in the suite, and leaves out the cost tests, which hold what the shortcuts build.
A test that holds what one shortcut builds (the variables a call keeps, a table's width) skips itself with
`skip_when_shortcut_is_off`.

## What off does not build

These shortcuts are left on by `PLAIN=1`, since their plain form does not build every game. Each is a finding, in the
`limit` of its entry, and still turns off by name:

- `branches_not_taken`: a side the known test rules out may hold code that cannot build there.
- `not_nil`, `class_narrowing`, `place_checks`: a value that may be nil is refused where a call needs a number or one
  class, and Ruby's own test would have ruled it out.
- `parts_by_value`: a room holds numbers, flags, Symbols and objects, not an Array, a String or the game.
- `known_once_part`: the part made as the game plays is held the same way.
- `array_tables`: `values_at`, `for`, nil items and Strings are built only as tables.
- `copies_left_out`: a verb that follows a number refuses a copy.

## Planted faults

`test_shortcuts_off.rb` holds one planted fault for each shortcut: a `Shortcuts` subclass (`PlantedProof`) whose `proved` gives
a wrong answer to one name while it is on. A game is played four ways: right with all on, the fault is seen, the fault is
gone with that switch off, and right with every switch off. The fault lives in the test and never in a shipped path.
The table width fault is read from the IR table nodes, since the interpreter does not narrow table entries.

