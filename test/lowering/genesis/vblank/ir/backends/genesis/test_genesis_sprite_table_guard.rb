# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# The runtime keeps a row for a reader of each sprite it places, room for as many as the console has
# sprites. The build refuses a game that can show more, and these play one with that check switched
# off, as a game would be if the check counted short: the rows stop where their room ends, and
# nothing of the game's is written over.
class TestGenesisSpriteTableGuard < Minitest::Test
  include CompiledProgram

  runs_on_the_main_ractor! # switches the sprite check off for the whole process

  Verifier = VBlank::Diagnostics::Verifier
  Check = VBlank::IR::Guardrails::Checks::TooManySprites

  def teardown
    @reader&.close
  end

  def test_sprites_past_the_table_leave_the_games_variables_whole
    built = without_sprite_check { cartridge }
    @reader = Verifier.new(built, frames: 30, vars: built.var_addresses)

    assert_operator @reader.var(:passes), :>, 10, "the game plays on"
    assert_equal 1400, @reader.var(:total), "the list the game keeps is as it set it"
  end

  private def without_sprite_check
    Check.alias_method(:detect_counted, :detect)
    Check.define_method(:detect) { |_program| [] }
    yield
  ensure
    Check.alias_method(:detect, :detect_counted)
    Check.remove_method(:detect_counted)
  end

  # A hundred and sixty letters on the screen at once, twice what the console has places for, and a
  # list of two hundred sevens that the game adds up on every pass.
  private def cartridge
    program = compiled_program(options: VBlank::Cartridge::Options.new(console: :genesis)) do
      screen :tiled
      marks = Array.new(200, 7)
      passes = 0
      total = 0
      # Each letter written on its own, so that each is a sprite.
      20.times do |at|
        column = 8 + (at * 6)
        draw_text "A", column, 8, :white
        draw_text "B", column, 16, :white
        draw_text "C", column, 24, :white
        draw_text "D", column, 32, :white
        draw_text "E", column, 40, :white
        draw_text "F", column, 48, :white
        draw_text "G", column, 56, :white
        draw_text "H", column, 64, :white
      end
      game_loop do
        passes += 1
        marks[passes % 200] = 7
        total = 0
        marks.each { |mark| total += mark }
      end
    end
    VBlank::IR::Backends::Genesis.new.build(program)
  end
end
