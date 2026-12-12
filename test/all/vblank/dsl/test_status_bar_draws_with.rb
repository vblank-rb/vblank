# frozen_string_literal: true

require "test_helper"
require "differential"
require "status_bar_games"

# A status bar that fades with the field under it: `bar.draw_with [lists], showing: step` is the
# word a background takes (test/all/vblank/dsl/test_background_draws_with.rb), and the bar's tiles
# show another list of colours by place without a cell being drawn again. Given the same step as
# the field, the bar shows the field's colours on every frame.
class TestStatusBarDrawsWith < Minitest::Test
  include Differential
  include StatusBarGames

  OWN = %i[transparent red green].freeze
  STEPS = %i[yellow white cyan].freeze

  # A field and a bar of one-colour tiles drawn from OWN, three lists that show a colour of their
  # own in the tiles' first place, and a counter given to both as the step. Step 3 is none of the
  # lists, so both are drawn in their own colours then.
  private def field_and_bar(bar_steps: true)
    compiled_program("A bar that fades with its field") do
      screen :tiled
      image :solid, width: 8, height: 8, data: Array.new(64, :red), colors: OWN
      STEPS.each_with_index { |color, at| colors :"s#{at}", [:transparent, color, :green] }
      tiles :ground, "#" => :solid
      field = background :field, tiles: :ground, map: Array.new(32) { "#" * 32 }
      bar = status_bar :score, tiles: :ground, map: ["#" * 32, "#" * 32], top: screen_height - 16
      pass = 0
      game_loop do
        pass += 1
        field.draw_with %i[s0 s1 s2], showing: pass % 4
        bar.draw_with %i[s0 s1 s2], showing: pass % 4 if bar_steps
      end
    end
  end

  def test_the_bar_shows_the_same_colors_as_the_field_on_every_frame
    prog = field_and_bar
    shown = (2..10).map do |frames|
      screen = game_player.run(prog, frames: frames).screen
      assert_equal screen.pixel(4, 4), screen.pixel(4, screen_height - 4), "the bar follows the field after #{frames} frames"
      screen.pixel(4, screen_height - 4)
    end

    assert_equal STEPS.map { |color| Color.resolve(color) }.sort, (shown & STEPS.map { |c| Color.resolve(c) }).uniq.sort,
                 "the bar walked through every list"
    assert_includes shown, RED, "and through its own colours, for a step past the lists"
  end

  def test_a_bar_not_given_a_step_stays_in_its_own_colors
    screen = game_player.run(field_and_bar(bar_steps: false), frames: 6).screen

    assert_equal RED, screen.pixel(4, screen_height - 4)
  end

  # A bar with tiles and lists of its own beside a field with others, as a game's bar has: each
  # follows its own lists, by the one step.
  private def field_and_bar_with_lists_of_their_own
    compiled_program("A bar with lists of its own") do
      screen :tiled
      image :solid, width: 8, height: 8, data: Array.new(64, :red), colors: OWN
      image :plate, width: 8, height: 8, data: Array.new(64, :blue), colors: %i[transparent blue green]
      STEPS.each_with_index { |color, at| colors :"s#{at}", [:transparent, color, :green] }
      colors :b0, %i[transparent magenta green]
      colors :b1, %i[transparent white green]
      tiles :ground, "#" => :solid
      tiles :plates, "#" => :plate
      field = background :field, tiles: :ground, map: Array.new(32) { "#" * 32 }
      bar = status_bar :score, tiles: :plates, map: ["#" * 32, "#" * 32], top: screen_height - 16
      pass = 0
      game_loop do
        pass += 1
        field.draw_with %i[s0 s1 s2], showing: pass % 4
        bar.draw_with %i[b0 b1], showing: pass % 3
      end
    end
  end

  def test_a_bar_with_tiles_and_lists_of_its_own_follows_its_step
    prog = field_and_bar_with_lists_of_their_own
    shown = (2..10).map { |frames| game_player.run(prog, frames: frames).screen.pixel(4, screen_height - 4) }

    assert_includes shown, Color.resolve(:magenta)
    assert_includes shown, Color.resolve(:white)
    assert_includes shown, BLUE, "its own colours, for a step past its lists"
    [3, 6].each { |frames| assert_backends_agree(prog, frames: frames) }
  end

  def test_the_two_backends_agree_about_a_recoloured_bar
    [3, 5, 8].each { |frames| assert_backends_agree(field_and_bar, frames: frames) }
  end
end
