# DSL reference: Slices

The map of every page is `.claude/rules/dsl-reference.md`. **On this page** has a line for each
verb here; the entries after it tell each one in full.

## On this page

- `slices: { name: { features:, settings:, starts: } }` — on `VBlank.game`, beside `features:`: names a smaller build of the game to work on one part of it.
- `game.slice(:name, ...)` — the game built as those slices say; the same game `with_features(...).with_settings(...).starting_with(...)` builds.
- `silent` — VBlank's own slice in every game: no sound or music at all, so a picture can be worked on faster. `sample(:door) { render(...) }` takes its data as a block that a silent build never runs.
- `vblank build|run|preview game.rb --slice NAME` / `vblank slices game.rb` — build one or more slices alone, and list the ones a game names.

## In full

- `slices: { floor_one: { settings: { floors: 1 } } }` — **a name for a smaller build, so a save rebuilds in seconds.** A slice is the floor, board or screen you are working on, built alone. It holds three keys and nothing else: `features:` (the features it builds alone, as `with_features` takes them), `settings:` (what `setting` reads, as `with_settings` takes them) and `starts:` (where variables and lists start, as `starting_with` takes them). Name slices along the game's own lines, and put in each what it takes to reach the part: a board that is reached through the opening needs the opening too.

  ```ruby
  VBlank.game "CAVE", consoles: %i[gba], features: { hero: %i[lamp], lamp: [], bat: [] },
              slices: { hero_room: { features: %i[hero], settings: { room: 2 }, starts: { hero_x: 40 } },
                        bat_only: { features: %i[bat] } } do
    room = setting :room, 1
    hero_x = 20                  # where the hero starts, which `starts:` moves
    game_loop do
      hero_x += 1 if feature?(:hero) && held(:right)
      ...
    end
  end
  ```

  A game that names no slices builds as it always did. **Game code never asks which slice it is in:** it asks `feature?` and `setting`, as before. A slice is for development only. Past its edge the game may stop or show a black screen, and nothing softens that: never ship a slice, and do not test its edge.

  **A slice is checked where the game is named.** A feature the game does not declare, a key other than the three, a name that is not a Symbol, and the name `silent` (VBlank's own) are each refused in plain words. Worked example: `examples/lit_corridor.rb` (`--slice unlit`). Tests: `test/all/vblank/cartridge/test_game_slices.rb`.

- `game.slice(:name, ...)` — **the slice as a handle.** It is exactly `game.with_features(...).with_settings(...).starting_with(...)` of what the slice holds, so everything that takes a handle takes a slice: `program`, `build_rom`, a `CartridgeCache`, `game_player`. With several names the slices are combined: their features are joined, and their settings and starts are merged. A setting or a start that two slices give with the same value is given once. With two different values it is refused, naming both slices. A slice taken from a slice (or from a handle that has settings already) joins the same way. A slice that names no features takes no position on them: alone it builds every feature, and joined with a slice that names features the result is that slice's features. With no name, `slice` is the game as it is.

  ```ruby
  game_player.run(Cave.game.slice(:hero_room, :bat_only).program, frames: 60)
  ```

  Friendly errors: a name the game does not declare (with the ones it does), a game that declares none, and two slices that disagree.

- `vblank build game.rb --slice NAME` (also `run` and `preview`) — **build one slice, or several together.** `--slice floor_one --slice ammo` and `--slice floor_one ammo` are the same. With no `--slice` the whole game is built. `--set` adds to the slice. A setting both give with the same value is given once. With two different values it is refused, naming the slice and `--set`. `vblank slices game.rb` lists the slices the game names, with what each builds. `vblank run` keeps the game it wrote for each set of slices apart, so two slices of one file never play each other's build. A file that ends by registering a smaller build of its own (`GAME.with_features(...).register`) refuses `--slice`: name that build in `slices:` instead.

- `silent` — **every game has this slice: the game with no sound at all.** `vblank run game.rb --slice silent` (or `game.slice(:silent)`) builds every sound verb as nothing. A declaration (`define_sound`, `song`, `songs`, `sound_effects`, `sample`, `instrument`, `chip_song`, `chip_effect`, `sound_driver`) stores nothing and hands back a stand-in, so `sfx.play :hit` and `clip.play` still read as they did and do nothing. A play (`beep`, `noise`, `wave`, `play_song`, `stop_music`, `hold_music`) records no statement. The lists keep their names, so `music.count` and a name a game gets wrong answer as they do with sound; a list made by a block cannot say how many it holds. `music_volume` stays a number the game keeps, with the same start and the same range, so a slider or a wait for a fade reads what it reads with sound; `fade_music_out` and `fade_music_in` move it as they do with sound. The `sound:` settings of the game line set nothing. No sound goes into the cartridge, no console adds its sound code, and the interpreter's sound log is empty. The picture is the picture of the game with sound, frame by frame. It joins your own slices: `--slice silent floor_one`. A game cannot name a slice `silent` of its own.

**Work your game does before it hands data to a sound verb still runs**, such as rendering an AdLib track to samples. To skip that work in a silent build, give the verb the data as a block: the block is run only where sound is built.

```ruby
clip = sample(:door, rate: 22_050) { Audio::OPL2Track.render(DOOR_WRITES, rate: 22_050) }
chime = chip_song(:chime, chip: :adlib, ticks_per_second: 700) { read_the_log("chime.imf") }
```

The verbs that take data (`sample`, `instrument`, `chip_song`, `chip_effect`, `songs`, `sound_effects`) take the block in place of `pcm:` or `from:`, `writes:` or `imf:`, `pitches:`, and the scores. A verb given both its data and a block is refused. A game that does not use the block builds as it did. Worked example: `test/all/vblank/builder/test_silent_slice.rb`.

## Tests

**A game's tests build the smallest slice that holds what they test, and a few end-to-end tests build the whole game.** The folder tells which is which. `VBlank::Testing` has the declarations (`lib/vblank/testing/sliced_tests.rb`).

```ruby
# test/test_helper.rb: once, where the whole game comes from. A block, since a game made from
# a data pack is made when the first test asks.
class Minitest::Test
  include VBlank::Testing
  sliced_from { PinballGame.from_the_pack }
end

# test/fields/test_red_field_spinner.rb: a slice test, the default.
class TestRedFieldSpinner < Minitest::Test
  slice :red_board                     # or: slice features: %i[opening red_field]
  def test_a_spin_charges_the_spinner
    run = game_player.run(sliced_game.program(console: game_console), frames: 600)
    assert_equal 1, run[:spinner_charge]
  end
end

# test/whole/test_whole_game_tape.rb: an end-to-end test, the check that a slice and the game agree.
class TestWholeGameTape < Minitest::Test
  whole_game
  def test_three_balls_lost_reach_the_high_score_table
    run = game_player.run(whole_game.program(console: game_console), tape: WHOLE_GAME_TAPE)
  end
end
```

`slice :a, :b` builds slices together, as `game.slice(:a, :b)` does. A class and its subclasses share one slice. **The game is made once, where the class is written**, on the main Ractor, and every test shares it, in a Ractor each or not: `sliced_from` takes a block that reads constants and calls methods (a local variable is refused where it is written, since a test in a Ractor cannot read one), and the game it makes is shared when it is shareable (frozen strings, and a block that reads no local variable). A game that is not shareable is made again by each test that runs in a Ractor. Each test still builds its own program from the handle, as with any handle. A slice or `whole_game` that cannot be built (a name the game does not have) is refused where the class is written, and not by its first test. The declarations check each other, in plain words: `whole_game` outside `test/whole/` is refused, `slice` inside it is refused, a class takes one of the two, `whole_game` called from a slice test is refused, and a slice that builds what the helper's game builds (every feature, and the same settings and starts) is refused as a slice. A game with neither declaration tests as it did.

**`rake test`, `rake test:golden`, the group tasks and each lowering's task leave `test/whole/` out.** `rake test:whole` plays it alone, on every lowering that plays each, and `rake test:all` plays it after the rest, a run for each lowering that ends with its own line ("GBA lowering, whole game"). A game with no file there has no `test:whole`. `rake test TEST=test/whole/test_x.rb` plays one file. After a FAIL_FAST stop, RESUME plays the rest of the suite from the record and then every whole-game run again: the record keeps none of them. The folder is `test/whole/` for every game.

**The whole game's builds are kept in a cache of their own**, so many small slice builds never push the few large ones out: `VBlank::Testing.build_unmeasured(cache: BUILDS, whole_cache: VBlank::Testing::CartridgeCache.whole)`. The handle `whole_game` gives is marked as the whole game (`Game#as_whole_game`), and the mark is what sends its builds there, so a helper that always passes a setting still has a whole game. A cache that keys on the handle keeps a slice apart from the whole game already. Without `whole_cache` every build goes to `cache`, as before.
