# frozen_string_literal: true

require "test_helper"

# A fraction is refused where flooring it would build a game that does nothing: a step added to a
# whole number the console keeps (a sprite's place or angle, a view's place), and a number the game
# reads back from a sprite, a background, a light, a status bar or the music. The message gives the
# way to write it with a number the game keeps.
class TestFractionSteps < Minitest::Test
  def test_a_sprite_moved_by_a_fraction_is_refused
    refused "`move` on a sprite",
            ->(hero, _world, s, _m) { hero.move s, 0 },
            ->(hero, _world, _s, _m) { hero.move 0.5, 0 },
            ->(hero, _world, _s, _m) { hero.move 2.0, 0 },
            ->(hero, _world, _s, m) { hero.move m, 0 },
            ->(hero, _world, s, _m) { hero.move :left, by: s }
  end

  def test_a_view_scrolled_by_a_fraction_is_refused
    refused "`scroll_by` on a background",
            ->(_hero, world, s, _m) { world.scroll_by s, 0 },
            ->(_hero, world, _s, _m) { world.scroll_by 0, 0.5 },
            ->(_hero, world, _s, _m) { world.scroll_by 1.5, 0 },
            ->(_hero, world, _s, m) { world.scroll_by m, 0 }
  end

  # Above the loop the line runs once, and floors there the same: it is refused naming the line.
  def test_a_step_by_a_fraction_above_the_loop_is_refused
    { "`scroll_by` on a background" => ->(_hero, world, _s) { world.scroll_by 0.5, 0 },
      "`move` on a sprite" => ->(hero, _world, _s) { hero.move 0.5, 0 },
      "`move_to` on a sprite" => ->(hero, _world, _s) { hero.move_to 1.5, 0 },
      "`turn` on a sprite" => ->(hero, _world, s) { hero.turn s } }.each do |verb, call|
      error = assert_raises(VBlank::BuildError) { stepping_above_the_loop(call).program(console: :gba) }
      assert_match(/\Atest_fraction_steps\.rb:\d+: #{Regexp.escape(verb)} cannot take a number that holds a fraction/, error.message)
    end
  end

  def test_a_sprite_turned_by_a_fraction_is_refused
    refused "`turn` on a sprite",
            ->(hero, _world, s, _m) { hero.turn s },
            ->(hero, _world, _s, _m) { hero.turn 1.5 },
            ->(hero, _world, _s, m) { hero.turn m }
  end

  def test_a_fraction_added_to_an_angle_is_refused
    refused "`angle +=` on a sprite",
            ->(hero, _world, s, _m) { hero.angle += s },
            ->(hero, _world, _s, m) { hero.angle += m },
            ->(hero, _world, _s, _m) { [hero].each { |one| one.angle += 0.5 } }
    refused "`angle -=` on a sprite", ->(hero, _world, _s, _m) { hero.angle -= 0.5 }
    refused "`angle +=` on a background", ->(_hero, world, _s, _m) { world.angle += 1.5 }
    refused "`angle -=` on a background", ->(_hero, world, s, _m) { world.angle -= s }
  end

  def test_a_fraction_given_to_a_step_of_a_chosen_sprite_is_refused
    { "`angle +=`" => ->(ships, k) { ships[k].angle += 0.5 },
      "`turn`" => ->(ships, k) { ships[k].turn 0.5 },
      "`move`" => ->(ships, k) { ships[k].move 0.5, 0 } }.each do |verb, call|
      error = assert_raises(VBlank::BuildError) { chosen_sprite_game(call).program(console: :gba) }
      assert_match(/\Atest_fraction_steps\.rb:\d+: #{Regexp.escape(verb)} on a sprite cannot take a number that holds a fraction/, error.message)
    end
  end

  # `ship.angle = ship.angle + 0.5` floored would never turn the ship.
  def test_a_worked_out_fraction_set_where_the_game_reads_it_back_is_refused
    { "`angle=` on a sprite" => ->(game) { game.hero.angle = game.hero.angle + 0.5 },
      "`face_angle` on a sprite" => ->(game) { game.hero.face_angle game.hero.angle + 0.5 },
      "`angle=` on a background" => ->(game) { game.world.angle = game.world.angle + 0.5 },
      "`rotate!` on a background" => ->(game) { game.world.rotate! game.s },
      "`show_map` on a background" => ->(game) { game.world.show_map game.world.showing + 0.5 },
      "`move_to` on a light" => ->(game) { game.light.move_to game.light.x + 0.5, game.light.y },
      "`radius=` on a light" => ->(game) { game.light.radius = game.s },
      "`dark +=` on a light" => ->(game) { game.light.dark += 0.5 },
      "`move_to` on a status bar" => ->(game) { game.bar.move_to game.bar.top + 0.5 },
      "`music_volume`" => ->(game) { music_volume music_volume + 0.5 } }.each do |verb, call|
      refused verb, call, game: :read_back_game
    end
  end

  def test_a_fraction_written_where_a_number_is_set_is_dropped
    read_back_game(->(game) do
      game.hero.angle = 90.5
      game.hero.face_angle 45.5
    end).program(console: :gba)
  end

  # The way the messages give for a place: the game keeps the number, and hands it to the verb
  # that sets. The angle's is in test_fraction_steps_on_the_advance.rb.
  def test_a_step_that_keeps_the_part_of_a_pixel_stops_at_a_wall
    player = game_player.run(walled_game.program(console: game_console), frames: 120)

    assert_operator player[:passes], :>, 90
    assert_equal [24, 100 - (player[:passes] / 2)], [player[:held_at], player[:walked_to]]
  end

  def test_a_place_the_game_keeps_steps_by_fractions
    player = game_player.run(kept_place_game.program(console: game_console), frames: 9)
    passes = player[:passes]

    assert_operator passes, :>, 4
    assert_equal [passes / 2, passes / 2], %i[scrolled_whole placed_whole].map { |name| player[name] }
  end

  # The handles a case is given, by name.
  Handles = Struct.new(:hero, :world, :light, :bar, :s)

  private def refused(verb, *calls, game: :stepping_game)
    calls.each do |call|
      built = game == :stepping_game ? stepping_game(call) : read_back_game(call)
      error = assert_raises(VBlank::BuildError) { built.program(console: :gba) }
      assert_match(/\Atest_fraction_steps\.rb:\d+: #{Regexp.escape(verb)} cannot take a number that holds a fraction/, error.message)
      assert_match(/To fix this, keep .+ in a variable of your game/, error.message)
    end
  end

  private def stepping_game(call)
    VBlank.game("STEP BY A FRACTION", consoles: %i[gba]) do
      screen :tiled
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      tiles :set, "a" => :dot
      world = background :world, tiles: :set, map: ["a" * 32] * 32
      hero = sprite :dot, at: [4, 4]
      s = 4
      s += 0.25
      m = 1
      game_loop do
        s += 0.5
        m += 0.5
        instance_exec(hero, world, s, m, &call)
      end
    end
  end

  private def read_back_game(call)
    VBlank.game("SET BY A FRACTION", consoles: %i[gba]) do
      screen :tiled
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      tiles :set, "a" => :dot
      world = background :world, tiles: :set, map: { one: ["a" * 32] * 32, two: ["a" * 32] * 32 }
      hero = sprite :dot, at: [4, 4]
      light = spotlight at: [20, 20], radius: 12, dark: 60
      bar = status_bar :score, tiles: :set, map: ["a" * 30], top: 140
      enable_sound
      s = 4
      s += 0.25
      game_loop do
        s += 0.5
        instance_exec(Handles.new(hero, world, light, bar, s), &call)
      end
    end
  end

  private def stepping_above_the_loop(call)
    VBlank.game("STEP ABOVE THE LOOP", consoles: %i[gba]) do
      screen :tiled
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      tiles :set, "a" => :dot
      world = background :world, tiles: :set, map: ["a" * 32] * 32
      hero = sprite :dot, at: [4, 4]
      s = 4
      s += 0.25
      instance_exec(hero, world, s, &call)
      game_loop { s += 0.5 }
    end
  end

  private def chosen_sprite_game(call)
    VBlank.game("STEP A CHOSEN SPRITE", consoles: %i[gba]) do
      screen :tiled
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      ships = [sprite(:dot, at: [4, 4]), sprite(:dot, at: [40, 40])]
      k = 0
      game_loop do
        k = 1 - k
        instance_exec(ships, k, &call)
      end
    end
  end

  # An 8 pixel wall at column 4, which a step longer than the way to it would jump.
  private def walled_game
    VBlank.game("A STEP AT A WALL", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :tiled
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      image(:brick, "#" => :red) { (["########"] * 8).join("\n") }
      tiles :set, "a" => :dot, "w" => :brick, solid: ["w"]
      ground = background :ground, tiles: :set, map: ["    w" + (" " * 27)] * 32
      hero = sprite :dot, at: [8, 8]
      hero.blocked_by ground
      walker = sprite :dot, at: [100, 40]
      rest = 0
      back = 0
      passes = 0
      held_at = 0
      walked_to = 0
      game_loop do
        passes += 1
        rest += 0.5
        hero.move rest.to_i, 0
        rest -= rest.to_i
        back -= 0.5
        walker.move back.to_i, 0
        back -= back.to_i
        held_at = hero.x
        walked_to = walker.x
      end
    end
  end

  private def kept_place_game
    VBlank.game("PLACES KEPT", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :tiled
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      tiles :set, "a" => :dot
      world = background :world, tiles: :set, map: ["a" * 32] * 32
      hero = sprite :dot, at: [4, 4]
      across = 0
      place = 0
      passes = 0
      scrolled_whole = 0
      placed_whole = 0
      game_loop do
        passes += 1
        across += 0.5
        place += 0.5
        world.scroll_to across, 0
        hero.move_to place.to_i, 4
        scrolled_whole = across.to_i
        placed_whole = hero.x
      end
    end
  end
end
