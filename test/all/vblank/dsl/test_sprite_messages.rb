# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# What an author reads when a game asks a sprite for something it cannot do. An author writes
# `sprite` and never names a class, so no message names one.
class TestSpriteMessages < Minitest::Test
  include CompiledGame

  DOT = "########\n" * 8

  # The message of the error the game +block+ raises as it is built.
  private def message_of(&block)
    message = assert_raises(StandardError) { compiled_game("SPRITEMSG", &block) }.message

    refute_match(/DSL::|HardwareSprite/, message)
    message
  end

  # What the build prints where its checks stop the game +block+, as for a line that stops the
  # game each time it plays.
  private def stop_of(&block)
    printed = StringIO.new
    assert_raises(VBlank::StoppedByChecks) do
      VBlank.game("SPRITESTOP", consoles: [game_console], &block)
            .checked_program(err: printed, console: game_console)
    end

    refute_match(/DSL::|HardwareSprite/, printed.string)
    printed.string
  end

  def test_a_painted_sprite_given_an_angle_says_what_to_use
    message = message_of do
      screen :bitmap
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      game_loop { hero.angle = 90 }
    end

    assert_match(/sprite :dot cannot turn.*over_picture/m, message)
  end

  def test_a_painted_sprite_asked_its_angle_says_what_to_use
    message = message_of do
      screen :bitmap
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      game_loop { hero.x = hero.angle }
    end

    assert_match(/sprite :dot cannot turn.*over_picture/m, message)
  end

  def test_a_painted_sprite_resized_in_the_loop_says_what_to_use
    message = message_of do
      screen :bitmap
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      game_loop { hero.scale = 2.0 }
    end

    assert_match(/sprite :dot cannot change size.*over_picture/m, message)
  end

  # The walls a sprite stops at are a background's solid tiles.
  def test_a_sprite_blocked_by_something_else_says_to_give_a_background
    { "sprite" => ->(wall) { sprite(:dot, at: [8, 8]).blocked_by wall },
      "Array" => ->(wall) { pool(:dots, capacity: 2) { field :x, 0 }.blocked_by wall } }.each_value do |call|
      message = message_of do
        screen :tiled
        image(:dot, "#" => :white) { DOT }
        instance_exec(box(20, 0, 8, 160), &call)
        game_loop {}
      end

      assert_match(/`blocked_by` takes a background.*`solid:`/m, message)
    end
  end

  def test_a_painted_sprite_blocked_by_a_background_says_what_to_use
    message = message_of do
      screen :bitmap
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      hero.blocked_by nil
      game_loop {}
    end

    assert_match(/sprite :dot is on `screen :bitmap`.*cannot stop at walls.*over_picture/m, message)
  end

  def test_a_painted_sprite_asked_if_it_can_move_says_what_to_use
    message = message_of do
      screen :bitmap
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      game_loop { hero.hide if hero.can_move?(:left) }
    end

    assert_match(/sprite :dot is on `screen :bitmap`.*cannot stop at walls.*over_picture/m, message)
  end

  def test_a_painted_sprite_turned_above_the_loop_is_named_in_the_refusal
    faced = message_of do
      screen :bitmap
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      hero.face_angle 90
      game_loop {}
    end
    turned = message_of do
      screen :bitmap
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      hero.turn 90
      game_loop {}
    end
    resized = message_of do
      screen :bitmap
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      hero.scale 2
      game_loop {}
    end

    assert_match(/sprite :dot cannot turn/, faced)
    assert_match(/sprite :dot cannot turn/, turned)
    assert_match(/sprite :dot cannot change size/, resized)
  end

  def test_a_painted_sprite_refuses_in_the_same_words_whatever_it_is_given
    message = message_of do
      screen :bitmap
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      hero.blocked_by
      game_loop {}
    end

    assert_match(/sprite :dot.*cannot stop at walls/m, message)
  end

  def test_a_painted_sprite_given_other_colors_is_offered_over_picture
    message = message_of do
      screen :bitmap
      colors :hot, [:transparent, :white]
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      game_loop { hero.draw_with :hot }
    end

    assert_match(/sprite :dot.*cannot draw_with.*over_picture: true/m, message)
  end

  def test_a_painted_sprite_put_in_a_layer_is_named_in_the_refusal
    message = message_of do
      screen :bitmap
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      game_loop { hero.put_in_layer :walking }
    end

    assert_match(/sprite :dot.*cannot put_in_layer/m, message)
  end

  # A direction name takes its step from `by:`, and a second number after it would do nothing.
  def test_a_direction_moved_with_a_second_number_names_by
    message = message_of do
      screen :tiled
      image(:dot, "#" => :white) { DOT }
      hero = sprite :dot, at: [4, 4]
      game_loop { hero.move :right, 2 }
    end

    assert_match(/does not use a second number.*by: 2/, message)
  end

  def test_a_pose_picked_by_a_sprite_names_that_sprite
    %i[bitmap tiled].each do |screen_kind|
      message = message_of do
        screen screen_kind
        image(:a, "#" => :red) { DOT }
        image(:b, "#" => :blue) { DOT }
        other = sprite :a, at: [0, 0]
        hero = sprite :hero, at: [8, 8], facing: { a: :a, b: :b }
        game_loop { hero.face %i[a b], showing: other }
      end

      assert_match(/showing: sprite :a\./, message)
    end
  end

  def test_a_sprite_put_in_a_string_is_named_as_the_game_did
    message = message_of do
      screen :tiled
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      raise ArgumentError, "got #{hero}"
    end

    assert_match(/got sprite :dot/, message)
  end

  def test_a_number_compared_with_a_sprite_names_the_sprite
    %i[bitmap tiled].each do |screen_kind|
      in_the_loop = stop_of do
        screen screen_kind
        image(:dot, "#" => :red) { DOT }
        hero = sprite :dot, at: [8, 8]
        n = 0
        game_loop { n = 1 if n > hero }
      end

      assert_match(/sprite :dot is not a number/, in_the_loop)
    end
  end

  def test_a_number_compared_with_a_sprite_above_the_loop_names_the_sprite
    message = message_of do
      screen :tiled
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      hero.move :left if 3 > hero
      game_loop {}
    end

    assert_match(/sprite :dot is not a number/, message)
  end

  def test_a_method_no_sprite_has_on_a_sprite_a_test_chose_is_named_as_a_sprites
    message = message_of do
      screen :tiled
      image(:dot, "#" => :red) { DOT }
      first = sprite :dot, at: [8, 8]
      second = sprite :other, image: :dot, at: [24, 8]
      n = 0
      game_loop do
        chosen = n > 0 ? first : second
        chosen.wiggle
        n += 1
      end
    end

    assert_match(/a sprite has no `wiggle`/, message)
  end

  def test_a_method_no_sprite_has_above_the_loop_is_named_as_a_sprites
    painted = message_of do
      screen :bitmap
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      hero.wiggle
      game_loop {}
    end
    tiled = message_of do
      screen :tiled
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      hero.wiggle
      game_loop {}
    end

    assert_match(/undefined method 'wiggle' for a sprite/, painted)
    assert_match(/undefined method 'wiggle' for a sprite/, tiled)
  end

  def test_a_method_no_sprite_has_in_the_loop_is_named_as_a_sprites
    painted = message_of do
      screen :bitmap
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      game_loop { hero.wiggle }
    end
    tiled = message_of do
      screen :tiled
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      game_loop { hero.wiggle }
    end

    assert_match(/`wiggle` on a sprite/, painted)
    assert_match(/`wiggle` on a sprite/, tiled)
  end

  def test_a_sprite_where_a_number_goes_is_named_as_the_game_did
    painted = message_of do
      screen :bitmap
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      game_loop { hero.x += hero }
    end
    tiled = message_of do
      screen :tiled
      image(:dot, "#" => :red) { DOT }
      hero = sprite :dot, at: [8, 8]
      game_loop { hero.x += hero }
    end

    assert_match(/sprite :dot/, painted)
    assert_match(/sprite :dot/, tiled)
  end

  def test_a_pose_a_sprite_lacks_names_the_sprite_as_the_game_did
    %i[bitmap tiled].each do |screen_kind|
      message = message_of do
        screen screen_kind
        image(:a, "#" => :red) { DOT }
        image(:b, "#" => :blue) { DOT }
        hero = sprite :hero, at: [0, 0], facing: { a: :a, b: :b }
        n = 0
        game_loop do
          n += 1 if pressed(:a) # a write, so that n is a number the game keeps
          hero.face %i[a c], showing: n
        end
      end

      assert_match(/sprite :hero cannot face :c/, message)
    end
  end
end
