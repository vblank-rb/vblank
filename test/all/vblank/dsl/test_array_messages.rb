# frozen_string_literal: true

require "test_helper"

# A thing shown as a red square.
NamedDrop = Struct.new(:x, :y) do
  drawn_as :drop
end

# A game that wrote an Array of Structs is told about that Array and its things. It wrote no
# `pool` line, and no page tells of one.
class TestArrayMessages < Minitest::Test
  def test_a_layer_the_stack_does_not_have
    message = refusal do
      layers :ground, :upper
      drops = Array.new(capacity: 4)
      drops << NamedDrop.new(1, 2)
      drops.put_in_layer :stairz
      game_loop { drops.each { |drop| drop.x += 1 } }
    end

    assert_names_the_array(message, /The Array `drops`.*no layer of that name/m)
  end

  def test_one_array_drawn_in_two_orders
    message = refusal do
      hero = sprite :drop, at: [0, 0]
      other = sprite :drop, at: [8, 0]
      drops = Array.new(capacity: 4)
      drops << NamedDrop.new(1, 2)
      draw_in_order hero, drops
      draw_in_order other, drops
      game_loop { drops.each { |drop| drop.x += 1 } }
    end

    assert_names_the_array(message, /The Array `drops` is in two/)
  end

  def test_more_sprites_than_the_console_keeps
    message = refusal do
      drops = Array.new(capacity: 600)
      drops << NamedDrop.new(1, 2)
      game_loop { drops.each { |drop| drop.x += 1 } }
    end

    assert_names_the_array(message, /Array `drops`/)
  end

  def test_more_memory_than_the_console_has
    message = refusal do
      marks = Array.new(100_000, 0)
      spot = 0
      sprite :drop, at: [0, 0]
      game_loop do
        marks[spot] += 1
        spot += 1
      end
    end

    assert_match(/the Array `marks`/i, message)
    refute_match(/\blist :|\bpool\b/, message)
  end

  # What the build says: the findings it prints and the error it stops with.
  private def refusal(&block)
    said = StringIO.new
    error = assert_raises(StandardError) do
      VBlank.build("MESSAGES", console: game_console, out: said, err: said) do
        screen :tiled
        image(:drop, "#" => :red) { "########\n" * 8 }
        instance_exec(&block)
      end
    end
    "#{said.string}\n#{error.message}"
  end

  private def assert_names_the_array(message, expected)
    assert_match(expected, message)
    refute_match(/\bpool\b|\binstances?\b|\blist :/, message)
  end
end
