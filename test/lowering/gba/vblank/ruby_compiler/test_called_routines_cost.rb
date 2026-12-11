# frozen_string_literal: true

require "test_helper"
require "all/vblank/ruby_compiler/test_called_routines"

require "stringio"
require "tmpdir"

# What the game loop's own code costs where it calls long methods of several parts. A long method
# the loop calls is a routine of its own, so the loop holds the calls and not every part's lines: the
# loop stays small enough for the console's quick memory, where code runs about two and a half
# times faster than from the cartridge.
class TestCalledRoutinesCost < Minitest::Test
  # A game written to a file defines classes, and a worker cannot set a constant of Object.
  runs_on_the_main_ractor!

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

  # Where the console's quick memory starts. A routine whose first address is below the cartridge's
  # (0x08000000) runs from the copy kept there.
  CARTRIDGE_START = 0x0800_0000

  # The game, written to a file because the compiler reads a method's source from one. Three parts
  # have a long method each, run for the first ninety passes only, so a survey of the game sees them
  # busy and the loop that follows idle. The loop is long and written out, as a game's own is.
  LOOP_FIRST_SOURCE = File.join(Dir.tmpdir, "vblank_loop_first_#{Process.pid}.rb")

  private def write_loop_first_game
    parts = %w[LoopFirstWarmA LoopFirstWarmB LoopFirstWarmC].each_with_index.map do |name, start|
      lines = (1..720).map { |k| "    @v = (@v * 3 + #{k}) & 0xFFFF" }.join("\n")
      "class #{name}\n  def initialize = @v = #{start}\n  def run\n#{lines}\n  end\nend\n"
    end
    loop_lines = (1..450).map { |k| "      q = (q * 3 + #{k}) & 0xFFFF" }.join("\n")
    File.write(LOOP_FIRST_SOURCE, <<~GAME)
      #{parts.join}
      VBlank.game "LOOPFIRST", consoles: %i[gba], plain_ruby: :compiled do
        screen :bitmap
        warm = [LoopFirstWarmA.new, LoopFirstWarmB.new, LoopFirstWarmC.new]
        t = 0
        q = 1
        game_loop do
          t += 1
      #{loop_lines}
          warm.each(&:run) if t < 90
        end
      end
    GAME
    eval(File.read(LOOP_FIRST_SOURCE), binding, LOOP_FIRST_SOURCE)
  end

  # The loop runs every pass, however little of it a survey saw run. Here three long routines run only
  # at the start, the first of them nearly fills the quick memory, and the loop is too big to fit beside
  # it: the loop is kept there, since it is what the game spends its time in.
  def test_the_loop_is_kept_in_the_quick_memory_over_routines_a_survey_saw_busy
    routines = write_loop_first_game.build_rom(out: StringIO.new, err: StringIO.new, profile: true).built.routines

    assert_operator routines.fetch(:__frame).begin, :<, CARTRIDGE_START, "the loop runs from the cartridge"
  end

  def test_the_loop_holds_the_calls_and_not_the_lines_of_long_updates
    bytes = loop_bytes

    assert_operator bytes, :<=, LOOP_BYTES_AT_MOST, "the loop's code takes #{bytes} bytes"
  end
end
