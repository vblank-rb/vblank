# frozen_string_literal: true

require "test_helper"
require "differential"

# `fade ..., by:` and `back_by:` on the Advance's cartridge, every pixel held to the interpreter.
# The cartridge walks its color tables with a sum of its own (GBA::PaletteTint#emit_channel_color),
# and learns which of the four fades is in force from one word wherever a list of colors is written
# again.
class TestFadeByStepsCartridge < Minitest::Test
  include Differential

  # Each kind in turn at amounts from below one end to past the other, a pass each.
  AMOUNTS = [-3, 0, 1, 5, 9, 15, 16, 22, 30, 31, 40].freeze
  KINDS = 4

  private def tiled(&each_pass)
    builder = Builder.new
    builder.instance_eval do
      screen :tiled
      colors :sea, [:transparent, rgb(3, 17, 29), rgb(31, 0, 9), rgb(12, 26, 1)]
      colors :sand, [:transparent, rgb(28, 5, 14), rgb(2, 30, 22), rgb(19, 8, 31)]
      image :stripes, width: 8, height: 8, colors: :sea, places: Array.new(64) { |i| [1, 1, 2, 2, 3, 3, 0, 0][i % 8] }
      image :blob, width: 8, height: 8, colors: :sea, places: [1] * 64
      tiles :ground, "#" => :stripes
      field = background :field, tiles: :ground, map: ["#" * 32] * 32
      guy = sprite :blob, at: [64, 40]
      pass = var :pass, 0
      asked = table :amounts, AMOUNTS
      game_loop do
        instance_exec(pass, field, guy, asked, &each_pass)
        pass += 1
      end
    end
    builder.finalize_program
    builder.program
  end

  # The pictures at each of +frames+.
  private def agree_at(program, frames, name)
    frames.each { |count| assert_backends_agree(program, frames: count, name: "#{name} #{count}") }
  end

  def test_every_kind_at_amounts_past_both_ends
    script = Array.new(KINDS * AMOUNTS.length) { |at| at }
    program = tiled do |pass, _field, _guy, asked|
      at = pass.clamp(0, script.length - 1)
      amount = asked[at % AMOUNTS.length]
      kind = at / AMOUNTS.length
      fade :white, by: amount if kind == 0
      fade :white, back_by: amount if kind == 1
      fade :black, by: amount if kind == 2
      fade :black, back_by: amount if kind == 3
    end

    agree_at(program, (2..(script.length + 3)).to_a, "every kind")
  end

  def test_written_numbers
    %i[white black].each do |toward|
      [0, 9, 31].each do |number|
        program = tiled { |_pass, _field, _guy| fade toward, by: number }
        agree_at(program, [4], "#{toward} by #{number}")
        program = tiled { |_pass, _field, _guy| fade toward, back_by: number }
        agree_at(program, [4], "#{toward} back_by #{number}")
      end
    end
  end

  # A list written again under the fade, and the sprite's, go in through the fade in force.
  def test_a_list_told_other_colors_under_the_fade
    program = tiled do |pass, field, guy|
      field.draw_with :sand if pass == 3
      guy.draw_with :sand if pass == 5
      field.draw_with :sea if pass == 9
      fade :white, by: 12 if pass >= 1
      fade :black, back_by: 14 if pass >= 7
    end

    agree_at(program, (3..13).to_a, "lists")
  end

  # A percentage tint, a fade the display does and a fade by steps each take the other's place.
  def test_it_takes_turns_with_a_tint_and_a_percentage_fade
    program = tiled do |pass, _field, _guy|
      tint :red, 40 if pass == 1
      fade :white, by: 9 if pass == 3
      fade :black, 50 if pass == 5
      fade :black, back_by: 20 if pass == 7
      tint :red, 25 if pass == 9
      fade :white, back_by: 25 if pass == 11
      fade :black, 0 if pass == 13
    end

    agree_at(program, (2..16).to_a, "turns")
  end

  # A game that asks for a fraction anywhere counts its percentages in finer steps.
  def test_beside_a_fine_tint
    program = tiled do |pass, _field, _guy|
      tint :red, 12.5 if pass == 1
      fade :white, by: 9 if pass == 4
      tint :red, 37.5 if pass == 7
    end

    agree_at(program, (3..10).to_a, "fine")
  end

  private def screens(&each_pass)
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      pass = var :pass, 0
      mode = var :mode, 0
      scene(:painted) do
        screen :bitmap, tear_free: true
        clear_screen rgb(3, 17, 29)
      end
      scene(:tiles) do
        screen :tiled
        image :stripes, width: 8, height: 8, data: Array.new(64, rgb(28, 5, 14))
        tiles :ground, "#" => :stripes
        background :field, tiles: :ground, map: ["#" * 32] * 32
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 6
        mode = 0 if pass == 12
        instance_exec(pass, &each_pass)
        case mode
        when 0 then call :painted
        when 1 then call :tiles
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  # The fade in force is kept across a change of screen.
  def test_it_crosses_screens
    program = screens do |pass|
      fade :white, by: 11 if pass == 3
      fade :black, back_by: 17 if pass == 9
    end

    # With two kinds of screen the check cannot work the console's frame out, so it is given: one
    # past the interpreter's for the set up, and one more from the change back to the painted
    # screen on, which takes the console a frame of its own to bring up.
    (4..18).each do |count|
      started = count < 12 ? count + 1 : count + 2
      assert_backends_agree(program, frames: count, console_frames: started, name: "screens #{count}")
    end
  end
end
