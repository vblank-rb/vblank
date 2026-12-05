# frozen_string_literal: true

require "test_helper"
require "all/vblank/ruby_compiler/test_called_routines"

require "stringio"

# What the game loop's own code costs where it calls long methods of several parts. A long method
# the loop calls is a routine of its own, so the loop holds the calls and not every part's lines: the
# loop stays small enough for the console's quick memory, where code runs about two and a half
# times faster than from the cartridge.
class TestCalledRoutinesCost < Minitest::Test
  # The most bytes the loop's code takes with four parts' long updates called from it. Measured
  # when this was written, the loop alone is 272 bytes and one update 484. Written in the loop, the
  # four updates made it 2156.
  LOOP_BYTES_AT_MOST = 400

  private def loop_bytes
    game = VBlank.game "CALLEDLOOP", consoles: %i[gba], plain_ruby: :compiled do
      screen :bitmap
      parts = [CalledRoutinePart.new(1), CalledRoutinePart.new(2), CalledRoutinePart.new(3), CalledRoutinePart.new(4)]
      m = 0
      game_loop do
        parts.each { |part| part.update(m + 1) }
        m = parts.sum(&:total) & 0xFFFF
      end
    end
    rom = game.build_rom(out: StringIO.new, err: StringIO.new, profile: false)
    span = rom.built.routines.fetch(:__frame)
    span.end - span.begin
  end

  # One part updated from three places, with the same number each time: one routine, not three.
  private def routines_of_one_part_called_three_times
    game = VBlank.game "CALLEDTHRICE", consoles: %i[gba], plain_ruby: :compiled do
      screen :bitmap
      part = CalledRoutinePart.new(1)
      m = 0
      game_loop do
        part.update(2)
        m += 1
        part.update(2) if m > 3
        part.update(2) if m > 6
      end
    end
    game.build_rom(out: StringIO.new, err: StringIO.new, profile: false).built.routines
  end

  def test_one_method_called_from_several_places_is_one_routine
    routines = routines_of_one_part_called_three_times
    made = routines.select { |name, _| name.to_s.start_with?("CalledRoutinePart_update") }

    assert_equal 1, made.size, "the update is built once: #{made.keys.inspect}"
    span = made.values.first
    assert_operator routines.fetch(:__frame).then { |frame| frame.end - frame.begin }, :<, span.end - span.begin,
                    "the loop holds three calls, which take less than the update does"
  end

  def test_the_loop_holds_the_calls_and_not_the_lines_of_long_updates
    bytes = loop_bytes

    assert_operator bytes, :<=, LOOP_BYTES_AT_MOST, "the loop's code takes #{bytes} bytes"
  end
end
