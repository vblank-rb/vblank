# Which places are played

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

Two dials of one class show that a place belongs to an object, not to a name:

```ruby
class Dial
  attr_accessor :level
end
left  = Dial.new
right = Dial.new
game_loop do
  left.level += 3        # level is played on left alone; right.level stays known
end
```

```
round 1: walk every game block, write nothing, note each place written   --> {left.@level}
round 2: walk again with those places played (a test may now reach more code)
...      stop when a round finds no new place
```



**A place is played when per-frame code writes it.** The places are:

- a setup local per-frame code can see: a local of the `VBlank.game` block or of a scope outside it;
- a local a lambda or block made in setup captured, keyed by the real binding it closed over, so
  two calls of `def counter = (n = 0; -> { n += 1 })` give two places;
- an instance variable of a real object, a class's instance variable, and a class variable
  (`@@count`), keyed by the class that holds it;
- a field of a real Struct, an item of a real Array, a value of a real Hash at a key, and the
  characters of a real String (`label << "!"`, `upcase!`);
- a global variable the game defines (`$level`): one fixed place. Ruby's own globals (`$stdout`,
  `$0`, `$~`, `$;`) are refused.

Anything else setup made stays Ruby, and per-frame code reads it as known.

Places are keyed by the real object, never by a name in the source: `@frames` of one
`FadedScreen` is a different place from `@frames` of another, and a writer `dial.level += 3`
makes `level` played on that dial alone. The compiler finds the played places by walking the
per-frame code from every game block, writing nothing, and noting every place written; then it
walks again with those places played, since a test that was known may now be played and reach more
code. It stops when a round finds no new place. The set only grows and the places are finite, so it
always stops. Played places are one of several things a build reads the game again for:
[Why a build reads a game more than once](where-it-sits-and-build-speed.md#why-a-build-reads-a-game-more-than-once).

A place also has a **path**: how setup reaches it from the game block's locals, such as
`copyright.@screen.@frames`. The path names the place's game variable (`player[:name]` in a test,
the profile, a save's layout) as today's names do, and it stays the same when the build runs again,
which "Making parts once" needs.

A throwaway prototype of the walk, run on Pokemon Pinball's copyright screen copied out of the
game, with a stub builder, found exactly the instance variables the game names with
`game_variables`, plus the two `var` handles, in two rounds, with no `game_variables` line read. It
also left out one the game names, `@first_frame`, because for the copyright screen's object the
branch that writes it is decided known and never taken. That is the gain of keying by object: a
place is played on the parts whose code writes it.

A played place starts at power-on from the value it holds when the build reaches the game: its
setup value. Two builds of one game (one per console) start from the same objects, since the build
never changes them.

A place setup gives a `var` handle (`showing = var :showing, 0`, `@phase = builder.var(...)`) is
that variable: per-frame writes go into it, and it keeps the name, width and save setting the
`var` line gave. Ruby's `var` answers its start, so a place holding a number that per-frame code
changes is what Ruby sees too.

## What the removed rewrite guessed, and the rule that replaced it

| The rewrite (removed) | What it guesses from the text | The compiler's rule |
|---|---|---|
| `Builder::Session` (`recording?`) | Whether a line runs as game code is a flag set while a game verb's block runs | Per-frame code is what game blocks reach by calls; the walk knows, and no flag exists while real Ruby runs |
| `LocalNames` (`game_array?`, `GAME_VERBS`, `RUBY_ITERATORS`) | Which local names are game state, from the verbs written near them; whether an `.each` is Ruby's or the game's from the receiver's spelling | A local is played when per-frame code writes it, keyed by its binding; a walk over a known collection is unrolled and one over a played one is a loop, by the value |
| `InstanceVariables` (`mark_changing`, `game_variables`), `library_file?` | Which instance variables are game state, from spellings such as `@x = 1 - @x`, the author's marks, or the file's way of loading | Played when per-frame code writes it, on that object, whatever the file; `game_variables` is read only for a chosen name and `saved: false` |
| `Writes.write` | Whether a write replaces a value or goes into the variable a name holds, from the place's spelling | Ruby's write, always: a played place takes the value; a known place written under a played test is played, since per-frame code writes it |
| `Steps` (`game_test?`, `equal_test`) | At run of the code, whether a value is the game's, and fixes for Ruby asking the wrong side (`3 == hp`) | Known or played is decided by the walk before any IR is made; an operator on a played value is compiled whichever side it is on |
| `Promotion` | When a plain value must become a game variable, from tests open around a line | A per-frame local becomes a console variable where paths with different values meet; a setup place by the written rule |
| `CallChanges`, `ItemQuestions` | Which calls change their receiver | `CoreEffects`, and known or played bounds |

