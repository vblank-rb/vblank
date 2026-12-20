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
    hero_x = var :hero_x, 20 if feature?(:hero)
    ...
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

- `silent` — **every game has this slice: the game with no sound at all.** `vblank run game.rb --slice silent` (or `game.slice(:silent)`) builds every sound verb as nothing. A declaration (`enable_sound`, `define_sound`, `song`, `songs`, `sound_effects`, `sample`, `instrument`, `adlib_song`, `adlib_effect`, `sound_driver`) stores nothing and hands back a stand-in, so `sfx.play :hit` and `clip.play` still read as they did and do nothing. A play (`beep`, `noise`, `wave`, `play_song`, `stop_music`, `hold_music`) records no statement. The lists keep their names, so `music.count` and a name a game gets wrong answer as they do with sound; a list made by a block cannot say how many it holds. `music_volume` stays a number the game keeps, with the same start and the same range, so a slider or a wait for a fade reads what it reads with sound; `fade_music_out` and `fade_music_in` move it as they do with sound. No sound goes into the cartridge, no console adds its sound code, and the interpreter's sound log is empty. The picture is the picture of the game with sound, frame by frame. It joins your own slices: `--slice silent floor_one`. A game cannot name a slice `silent` of its own.

**Work your game does before it hands data to a sound verb still runs**, such as rendering an AdLib track to samples. To skip that work in a silent build, give the verb the data as a block: the block is run only where sound is built.

```ruby
clip = sample(:door, rate: 22_050) { Audio::OPL2Track.render(DOOR_WRITES, rate: 22_050) }
chime = adlib_song(:chime, ticks_per_second: 700) { read_the_log("chime.imf") }
```

The verbs that take data (`sample`, `instrument`, `adlib_song`, `adlib_effect`, `songs`, `sound_effects`) take the block in place of `pcm:` or `from:`, `writes:` or `imf:`, `pitches:`, and the scores. A verb given both its data and a block is refused. A game that does not use the block builds as it did. Worked example: `test/all/vblank/builder/test_silent_slice.rb`.
