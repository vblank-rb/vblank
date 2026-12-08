# frozen_string_literal: true

require "test_helper"
require "stringio"
require "fm_part_tests"

# What the music player costs a Genesis frame with FM parts, read from where Genesis Plus GX says the time
# went (rom.profile): a song of one square part, of one FM part and of six, each striking a note every two
# frames or so.
#
# What was measured, as relationships (the numbers are on the tracker):
# - A song with no FM part costs what it did before FM parts existed: the FM voices' room in the player is
#   reserved only in a game whose songs have an FM part, and the sound processor's silence routine has its
#   FM keys only there (the emitted-size baseline, `rake emitted:check`, holds the same).
# - One FM part costs a few lines of the frame more than the square part, a note being about seven chip
#   writes (key off, the carriers' levels, speakers, pitch, key on) where a square note is two.
# - Six parts cost about ten times one part's, more than six: the player sends every write through the same
#   command walk, and the chip's busy flag, which each write waits on, is a larger share when writes come close together.
#   Most of the work is the walk, which is the same for every voice. Six parts striking in one frame, with the first
#   frame loading six instruments (about thirty writes each), still leave most of the frame spare.
# A bound below is a measured cost with room over it for a change that adds nothing to the cost.
class TestGenesisFMPartCost < Minitest::Test
  include FMPartTests

  # The game: a song of +kind+ (:square, :one or :six) with forty notes a part.
  private def profile_of(kind)
    bell = bell_instrument
    game = VBlank.game "FMCOST", consoles: %i[gba genesis] do
      enable_sound
      song(:tune) do
        tempo 450
        case kind
        when :square then voice(:lead) { |v| 40.times { v.note :C4, :sixteenth } }
        when :one then voice(:f0, plays: bell) { |v| 40.times { v.note :C4, :sixteenth } }
        when :six then 6.times { |n| voice(:"f#{n}", plays: bell) { |v| 40.times { v.note :C4, :sixteenth } } }
        end
      end
      play_song :tune
      game_loop { nil }
    end
    game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false).profile(out: StringIO.new, settle: 2, frames: 60)
  end

  def test_one_fm_part_leaves_most_of_the_tightest_frame_spare
    assert_operator profile_of(:one).fewest_lines_spare_unrounded, :>, 235
  end

  def test_six_fm_parts_striking_together_leave_most_of_the_tightest_frame_spare
    assert_operator profile_of(:six).fewest_lines_spare_unrounded, :>, 190
  end

  def test_six_fm_parts_leave_most_of_every_frame_idle_on_average
    assert_operator profile_of(:six).idle_share, :>, 0.8
  end

  def test_one_fm_part_costs_more_than_a_square_part_and_six_more_than_one
    square, one, six = %i[square one six].map { |kind| 1 - profile_of(kind).idle_share }

    assert_operator one, :>, square
    assert_operator six, :>, one
  end
end
