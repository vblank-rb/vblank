# Working on one part of a game

Each time you change a line, VBlank builds your whole game again. While a game is small, you do not notice. A big game takes longer to build, and the part that you work on can be a long way in: you walk through two rooms before you can try the bat in the third. A slice is a smaller build of your game that has only that part, and starts there. You name it once, where the game is named, and then you build and run it by that name.

## A game with three rooms

Hold right to walk on. Room 1 has a rat, room 2 is empty, and room 3 has a bat. To try it, make a new project:

```sh
vblank new cave
cd cave
bundle install
```

Then replace what is in `cave.rb` with this:

```ruby picture=loop frames=360 hold=right:20-330
# cave.rb
require "vblank"

Cave = VBlank.game "CAVE", consoles: %i[gba],
                   features: { rat: [], bat: [] },
                   slices: {
                     bat_room: { features: %i[bat], settings: { first_room: 3 }, starts: { hero_x: 40 } },
                     rat_room: { features: %i[rat] }
                   } do
  screen :tiled, backdrop: :black
  enable_sound
  define_sound :door, frequency: 440

  image :hero, "#" => :green, "." => :transparent do
    <<~ART
      ..####..
      ..####..
      ...##...
      .######.
      #.####.#
      ..####..
      ..#..#..
      .##..##.
    ART
  end
  image :rat, "#" => :white, "." => :transparent do
    <<~ART
      ........
      ........
      .##.....
      ####.##.
      .######.
      ..#####.
      ..#..#.#
      ........
    ART
  end
  image :bat, "#" => :magenta, "." => :transparent do
    <<~ART
      #......#
      ##.##.##
      ########
      ########
      #.####.#
      ...##...
      ........
      ........
    ART
  end

  room = setting :first_room, 1
  hero_x = 8
  rat_x = 200
  bat_y = 40
  bat_fall = 1

  draw_text "ROOM", 8, 8, :white
  draw_number room, 48, 8, :white
  hero = sprite :hero, at: [hero_x, 80]
  rat = sprite :rat, at: [rat_x, 80] if feature?(:rat)
  bat = sprite :bat, at: [160, bat_y] if feature?(:bat)

  game_loop do
    hero_x += 2 if held(:right)
    hero_x -= 2 if held(:left) && hero_x > 0
    if hero_x > 232
      if room < 3
        room += 1
        hero_x = 8
        beep :door
      else
        hero_x = 232
      end
    end
    hero.move_to hero_x, 80

    # A rat runs along the floor of room 1.
    if feature?(:rat)
      if room == 1
        rat.show
        rat_x -= 1
        rat_x = 232 if rat_x < 0
        rat.move_to rat_x, 80
      else
        rat.hide
      end
    end

    # A bat flies up and down in room 3.
    if feature?(:bat)
      if room == 3
        bat.show
        bat_y += bat_fall
        bat_fall = -bat_fall if bat_y < 32 || bat_y > 112
        bat.move_to 160, bat_y
      else
        bat.hide
      end
    end
  end
end

Cave.write_if_main
```

## Run one slice

The line `slices:` in the game names two slices. To work on the bat, run the one for its room:

```sh
bundle exec vblank run cave.rb --slice bat_room
```

The game starts in room 3, where the bat is. No walking. `build` and `preview` take `--slice` too:

```sh
bundle exec vblank build cave.rb --slice bat_room
bundle exec vblank preview cave.rb --slice bat_room
```

## What a slice can set

A slice holds up to three things. Each is a way to get to the part faster.

```ruby
# in cave.rb
Cave = VBlank.game "CAVE", consoles: %i[gba],
                   features: { rat: [], bat: [] },
                   slices: {
                     bat_room: { features: %i[bat], settings: { first_room: 3 }, starts: { hero_x: 40 } },
                     rat_room: { features: %i[rat] }
                   } do
```

**`settings:` tells the game a value while it is built.** The game asks for it with `setting`, and gives the value to use when nothing else is said:

```ruby
# in cave.rb
room = setting :first_room, 1
```

The whole game starts in room 1, and `bat_room` starts in room 3. Use a setting for where to begin: a room, a floor, a level.

**`starts:` changes where a variable starts**, by the name that the game gives it. Here `hero_x` starts at 40 and not at 8, so the hero stands where you want to try things. Use it for a place, a number of lives, the keys that the hero holds: anything that you would have to play to reach.

**`features:` builds only some parts of the game.** A feature is a part that a build can leave out. The game names its features with `features:`, and asks `feature?` before it uses one:

```ruby
# in cave.rb
rat = sprite :rat, at: [rat_x, 80] if feature?(:rat)
bat = sprite :bat, at: [160, bat_y] if feature?(:bat)
```

A slice that names features builds those and no others, so `bat_room` has no rat at all. A slice that names none builds them all. Use it to leave out the parts that you are not working on, which also leaves their pictures and code out of the build.

The game never asks which slice it is. It asks `setting` and `feature?`, as the whole game does.

## Several slices, and silent

Give `--slice` more than one name to build them together. Their features are joined, and their settings and starts are put together. If two of them give one name two different values, VBlank says which two and stops.

Every game also has a slice that you did not write, `silent`: the game with no sound and no music. Use it when you work on the picture, and do not want to hear the game each time:

```sh
bundle exec vblank run cave.rb --slice bat_room silent
```

To see the slices that a game names, and what each builds:

```sh
bundle exec vblank slices cave.rb
```

```text
bat_room  features: bat; settings: first_room=3; starts: hero_x=40
rat_room  features: rat
silent  (VBlank) no sound or music, to work on the picture faster
```

## Never give a slice to a player

A slice is for work on the game. Past the edge of its part, the game can stop or show a black screen, and nothing makes that softer. Build the game for players with no `--slice`, and test the whole game before you give it to anybody:

```sh
bundle exec vblank build cave.rb
```

## Test a slice

A test can play a slice too: `Cave.slice(:bat_room)` is the game that the slice builds. Replace what is in `test/test_cave.rb` with this, which checks that the bat flies down:

```ruby
# test/test_cave.rb
require "vblank/testing"
require_relative "../cave"

class CaveTest < Minitest::Test
  include VBlank::Testing

  def test_the_bat_flies_down_in_room_three
    played = game_player.run(Cave.slice(:bat_room).program, frames: 60)

    assert_operator played[:bat_y], :>, 40
  end
end
```

```sh
bundle exec rake test
```

A test of a slice builds only that part. Keep a few tests of the whole game too, so that you know the parts still fit. The other file of the new project, `play.rb`, is about the paddle of the example: delete it, or change it.
