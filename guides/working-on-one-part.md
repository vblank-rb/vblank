# Working on one part of a game

The part of a game that you work on can be a long way in: you walk through two rooms before you can try the bat in the third. A slice is a smaller build that has only that part, and starts there.

## A game with three rooms

Make a new project:

```sh
vblank new cave
cd cave
bundle install
```

Then replace what is in `cave.rb` with this. You are the tall green block, and holding right walks you on. Room 1 has a white rat, room 2 is empty, and room 3 has a red bat.

```ruby picture=loop frames=360 hold=right:20-330
# cave.rb
require "vblank"

Cave = VBlank.game "CAVE",
  consoles: %i[gba],
  features: { rat: [], bat: [] },
  slices: {
    bat_room: {
      features: %i[bat],
      settings: { first_room: 3 },
      starts: { hero_x: 40 }
    },
    rat_room: { features: %i[rat] }
  } do
  screen :tiled
  image(:hero, "#" => :green) { "########\n" * 16 }
  image(:rat, "#" => :white) { "################\n" * 8 }
  image(:bat, "#" => :red) { "########\n" * 8 }

  room = setting :first_room, 1
  hero_x = 8
  hero = sprite :hero, at: [hero_x, 72]
  rat = sprite :rat, at: [180, 80] if feature?(:rat)
  bat = sprite :bat, at: [160, 40] if feature?(:bat)
  draw_text "ROOM", 8, 8, :white
  draw_number room, 48, 8, :white

  game_loop do
    hero_x += 2 if held(:right) && hero_x < 232
    if hero_x >= 232 && room < 3
      room += 1
      hero_x = 8
    end
    hero.move_to hero_x, 72
    if feature?(:rat)
      room == 1 ? rat.show : rat.hide
    end
    if feature?(:bat)
      room == 3 ? bat.show : bat.hide
    end
  end
end

Cave.write_if_main
```

The project's test and `play.rb` are about the paddle that was there before: delete them, or change them.

## Run one slice

`slices:` names two slices. To work on the bat, run the one for its room:

```sh
bundle exec vblank run cave.rb --slice bat_room
```

The game starts in room 3, where the bat is. `build` and `preview` take `--slice` too.

## What a slice can set

A slice holds up to three things:

```ruby
# in cave.rb
    bat_room: {
      features: %i[bat],
      settings: { first_room: 3 },
      starts: { hero_x: 40 }
    },
```

- **`settings:`** gives the game a value while it is built. The game asks for it with `setting`, and says what to use when there is none: `setting :first_room, 1`. Use it for where to begin.
- **`starts:`** changes where a variable starts, by the name that the game gives it. Here the hero starts at 40 and not at 8. Use it for what you would have to play to reach: a place, a number of lives.
- **`features:`** builds only the parts it names. The game names its parts with `features:` too, and asks `feature?` before it uses one. So `bat_room` has no rat at all.

The game never asks which slice it is. It asks `setting` and `feature?`, as the whole game does.

## Good to know

Give `--slice` two names to build both together. Every game also has a slice called `silent`, with no sound or music: `--slice bat_room silent`. A test can play a slice too, as `Cave.slice(:bat_room)`. To see the slices that a game names:

```sh
bundle exec vblank slices cave.rb
```

```text
bat_room  features: bat; settings: first_room=3; starts: hero_x=40
rat_room  features: rat
silent  (VBlank) no sound or music, to work on the picture faster
```

## Never give a slice to a player

A slice is for work on the game. Go past its part, and the game can stop or show a black screen. Build the game for players with no `--slice`, and test the whole game first:

```sh
bundle exec vblank build cave.rb
```
