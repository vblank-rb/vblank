# frozen_string_literal: true

require "test_helper"
require "stringio"
require "power_on_profile_tests"
require "held_keys_profile_tests"

# A Genesis cartridge measured as it runs (Diagnostics::GenesisProfiler): how many frames each pass
# took, and which code took them.
class TestGenesisProfile < Minitest::Test
  include PowerOnProfileTests

  private def power_on_console = :genesis

  include HeldKeysProfileTests

  private def held_keys_console = :genesis
  private def lacked_button = :select

  # A routine of the game's that does most of the work there is.
  BUSY = VBlank.game("BUSY", consoles: %i[genesis]) do
    total = 0
    func(:hard_work) { repeat(20) { total += 3 } }
    game_loop { call :hard_work }
  end

  def test_the_report_says_where_the_time_went_and_what_was_left
    out = StringIO.new
    result = BUSY.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false).profile(out: out, frames: 20)

    assert_equal 20, result.passes
    assert_operator result.idle_share, :>, 0.1
    assert_operator result.idle_share, :<, 1
    assert_operator result.fewest_lines_spare, :>, 10
    assert_operator result.fewest_lines_spare, :<, 262
    assert_equal result.fewest_lines_spare, result.fewest_lines_spare_unrounded.floor, "the same frame, unrounded"
    assert_kind_of Float, result.fewest_lines_spare_unrounded
    assert_match(/hard_work/, result.game.first.routine)
    assert_match(/lines to spare/, out.string)
  end

  # A routine with a loop and a test in it has places inside it that its jumps go to. Its time is
  # all under the routine's name, so a routine that is most of a pass is listed as most of it.
  def test_a_routine_is_listed_once_whatever_places_its_loops_and_tests_have
    game = VBlank.game("BRANCHY", consoles: %i[genesis]) do
      total = var :total, 0
      func(:hard_work) do
        repeat(20) do
          if total > 30
            total -= 7
          else
            total += 3
          end
        end
      end
      game_loop { call :hard_work }
    end
    result = game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false).profile(out: StringIO.new, frames: 20)
    routines = result.game.map(&:routine)

    assert_equal routines.uniq, routines
    assert_equal 1, routines.grep(/hard_work/).length, "listed: #{routines.inspect}"
    assert_equal 1, routines.grep(/\Amain/).length, "listed: #{routines.inspect}"
    assert_operator result.game.first.share, :>, 0.5 * (1 - result.idle_share), "the routine is most of what the game spent"
  end

  # Only the second player's A does work, far more than the loop does by itself.
  SECOND_WORKS = VBlank.game("SECOND", consoles: %i[genesis], players: 2) do
    total = 0
    func(:work) { repeat(2_000) { total += 3 } }
    game_loop { call :work if held(:a, player: 2) }
  end

  def test_keys_can_hold_the_second_players_button
    rom = SECOND_WORKS.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
    still = rom.profile(out: StringIO.new, frames: 20).idle_share
    pressed = rom.profile(out: StringIO.new, frames: 20, keys: %i[p2_a]).idle_share

    assert_operator pressed, :<, still - 0.1
  end

  def test_held_keys_of_a_player_the_console_does_not_seat_are_refused_in_plain_words
    rom = SECOND_WORKS.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
    tape = VBlank::Playthroughs::Tape.parse("vblank tape 1\nrecorded on: SECOND 0x00000000\nstarts from: power-on\n\n5 p6_a\n")

    [-> { rom.profile(out: StringIO.new, frames: 3, keys: %i[p6_a]) },
     -> { rom.profile(out: StringIO.new, tape: tape, frames: 1..3) }].each do |profile|
      error = assert_raises(ArgumentError, &profile)
      assert_match(/player 6/, error.message)
      assert_match(/5 controllers/, error.message)
    end
  end
end
