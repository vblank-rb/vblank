# frozen_string_literal: true

require "test_helper"
require "stringio"
require "white_room_light_games"

# A light whose shape reads `frames_since_power_on`, on a cartridge whose passes are long. The
# light's rows are worked out at the end of a pass, for the count the next wake is expected to hold.
# Where a frame ends while they are being worked out, the wake holds one more than that, and the
# gap has to work them out again.
#
# How long a pass is comes from a busy loop, and its turns are measured in the emulator as the test
# runs. The same light darkening nothing works no rows out, so the turns that fit a frame with it
# and not with the light darkening are the turns whose pass ends its frame in the middle of the
# rows.
class TestLightFrameCountCartridge < Minitest::Test
  include WhiteRoomLightGames

  # More turns than a frame takes, and fewer.
  TURNS_SEARCHED = (100..200_000)

  def setup
    require_emulator!
  end

  # Passes that spend +turns+ of a loop, under a light with its right edge at 100 and the count.
  private def cartridge(turns, dark: 75)
    game = lit_room_block(dark: dark) do |light|
      light.shape { |_row| [80, 100 + (frames_since_power_on & 63)] }
      spent = 0
      now = 0
      game_loop do
        now = frames_since_power_on
        repeat(turns) { spent += 3 }
      end
    end
    VBlank.build("LONGPASS", console: :gba, out: StringIO.new, err: StringIO.new, &game)
  end

  # The frames each pass took, as the count the game read goes on. +check+ is shown each frame.
  private def pass_lengths(turns, dark: 75, &check)
    run = VBlank::Diagnostics::Verifier.new(cartridge(turns, dark: dark), frames: 8)
    counts = Array.new(12) do
      run.step(1)
      now = run.var(:now)
      check&.call(run, now)
      now
    end
    counts.each_cons(2).map { |before, after| after - before }.reject(&:zero?).uniq
  end

  # The most turns whose every pass fits one frame.
  private def most_turns_a_frame(dark:)
    TURNS_SEARCHED.bsearch { |turns| pass_lengths(turns, dark: dark) != [1] } - 1
  end

  def test_the_light_is_the_counts_however_long_a_pass_is
    lit = most_turns_a_frame(dark: 75)
    unlit = most_turns_a_frame(dark: 0)
    rows = unlit - lit
    assert_operator rows, :>, 8, "the light's rows take some of the frame"

    fitting = lit - rows
    ending_in_rows = [1, 2, 3].map { |quarter| lit + (rows * quarter / 4) }
    two_frames = unlit + rows
    lengths = [fitting, *ending_in_rows, two_frames].to_h do |turns|
      taken = pass_lengths(turns) do |run, now|
        [0, 80, 159].each { |row| assert_equal 100 + now, right_edge(run, row), "#{turns} turns a pass, row #{row}" }
      end
      [turns, taken]
    end

    assert_equal [1], lengths.fetch(fitting), "a pass that fits a frame"
    assert_equal [2], lengths.fetch(two_frames), "a pass that takes two"
    ending_in_rows.each do |turns|
      assert_equal [2], lengths.fetch(turns), "#{turns} turns take two frames with the rows"
      assert_equal [1], pass_lengths(turns, dark: 0), "#{turns} turns fit a frame without them"
    end
  end

  private def right_edge(run, row) = (0...240).select { |x| run.pixel(x, row)[:r] > 200 }.max + 1
end
