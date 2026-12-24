# frozen_string_literal: true

require "test_helper"

# A verb that defines a named thing answers its name, so a numbered set of things is plain Ruby:
# `patches = rows.map.with_index { |art, i| image :"patch_#{i}", data: art }`.
class TestVerbsAnswerNames < Minitest::Test
  RED = Color.resolve(:red)
  GREEN = Color.resolve(:green)

  # A picture 8 pixels square, of one colour.
  def self.square(color) = Array.new(8) { [color] * 8 }

  def test_each_verb_that_names_a_thing_answers_its_name
    answers = {}
    b = Builder.new
    b.instance_eval do
      screen :tiled
      enable_sound
      answers[:brick] = image(:brick, data: TestVerbsAnswerNames.square(:red))
      answers[:wall] = tiles(:wall, "#" => :brick)
      answers[:hurt] = colors(:hurt, %i[transparent red])
      answers[:coin] = define_sound(:coin, frequency: 988)
      answers[:tune] = song(:tune) { note :C4, :quarter }
      answers[:step] = func(:step) {}
      answers[:title] = scene(:title) {}
      answers[:mine] = font(:mine, on: "#") { glyph "A", "#" }
    end

    assert_equal answers.keys, answers.values
  end

  def test_a_build_without_sound_answers_the_same_names
    b = Builder.new
    b.extend(VBlank::Builder::SilentSound)

    assert_equal :coin, b.define_sound(:coin, frequency: 988)
    assert_equal(:tune, b.song(:tune) { note :C4, :quarter })
  end

  def test_the_pictures_a_set_answers_are_picked_by_number
    game = VBlank.game("SET", consoles: [game_console]) do
      screen :bitmap
      patches = %i[red green].each_with_index.map { |color, i| image :"patch_#{i}", data: TestVerbsAnswerNames.square(color) }
      pick = 0
      game_loop do
        pick = 1
        blit patches, 40, 40, showing: pick
      end
    end

    assert_equal GREEN, game_player.run(game.program(console: game_console), frames: 4).screen.pixel(44, 44)
  end

  def test_the_routines_and_tiles_a_set_answers_are_used_as_their_names_are
    game = VBlank.game("SET", consoles: [game_console]) do
      screen :tiled
      sets = [tiles(:wall, "#" => image(:brick, data: TestVerbsAnswerNames.square(:red)))]
      background :room, tiles: sets[0], map: Array.new(20) { "#" * 30 }
      total = 0
      steps = [func(:one) { total += 1 }, func(:two) { total += 10 }]
      at = 0
      game_loop do
        at = 1
        call steps[at] if total < 30
      end
    end
    run = game_player.run(game.program(console: game_console), frames: 8)

    assert_equal 30, run[:total]
    assert_equal RED, run.screen.pixel(44, 44)
  end

  def test_a_list_of_pictures_holding_nil_says_where
    error = assert_raises(ArgumentError) do
      b = Builder.new
      b.instance_eval do
        screen :bitmap
        image(:dot, data: [[:red]])
        blit [:dot, nil], 0, 0, showing: 0
      end
    end

    assert_match(/nil at place 1/, error.message)
  end

  def test_a_facing_picture_that_is_nil_says_where
    error = assert_raises(ArgumentError) do
      b = Builder.new
      b.instance_eval do
        screen :tiled
        image(:dot, data: [[:red] * 8] * 8)
        sprite :hero, at: [0, 0], facing: { left: :dot, right: nil }
      end
    end

    assert_match(/nil at place 1/, error.message)
  end
end
