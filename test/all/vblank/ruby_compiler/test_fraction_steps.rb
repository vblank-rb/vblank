# frozen_string_literal: true

require "test_helper"

# A verb that adds a step to a whole number the console keeps (a sprite's place or angle, a view's
# place) would floor it each pass, so that a step under 1 never moves. A fraction there is refused,
# and the message gives the way to write it with a number the game keeps.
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

  # The way the messages give for a place: the game keeps the number, and hands it to the verb
  # that sets. The angle's is in test_fraction_steps_on_the_advance.rb.
  def test_a_place_the_game_keeps_steps_by_fractions
    player = game_player.run(kept_place_game.program(console: game_console), frames: 9)
    passes = player[:passes]

    assert_operator passes, :>, 4
    assert_equal [passes / 2, passes / 2], %i[scrolled_whole placed_whole].map { |name| player[name] }
  end

  private def refused(verb, *calls)
    calls.each do |call|
      error = assert_raises(VBlank::BuildError) { stepping_game(call).program(console: :gba) }
      assert_match(/\Atest_fraction_steps\.rb:\d+: #{Regexp.escape(verb)} cannot take a number that holds a fraction/, error.message)
      assert_match(/keep the (place|angle) in a variable of your game, add the fraction to it/, error.message)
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
