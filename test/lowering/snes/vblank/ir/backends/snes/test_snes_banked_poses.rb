# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "scene_color_lists"
require "console/snes/vblank/builder/test_pack_pose_banks_on_the_super_nintendo"

# How many of the Super Nintendo's eight sets of sprite colours poses of several banks take
# (`image ..., banks:`): one for each bank they draw from, whichever poses draw from it.
class TestSNESBankedPoses < Minitest::Test
  include PackPoseBankColorGames
  include DistinctPoseBankColors

  SNES = VBlank::IR::Backends::SNES

  # Three poses that draw from banks 1, 2 and 3 take three sets between them: bank 1 is in two of
  # them. So five pictures of fifteen colours of their own fit beside them.
  def test_two_poses_of_one_bank_share_its_set_of_colors
    Dir.mktmpdir do |folder|
      rom = SNES.new.build(banked_poses_beside(folder, pictures: 5))

      refute_nil rom
    end
  end

  def test_banks_past_the_consoles_sets_of_colors_are_refused_in_plain_words
    Dir.mktmpdir do |folder|
      program = banked_poses_beside(folder, pictures: 6)
      error = assert_raises(SNES::LoweringError) { SNES.new.build(program) }

      assert_includes error.message, "8 sets of 15 colours"
      assert_includes error.message, "each bank of :mixed, :near and :far keeps its whole list of colours"
      assert_includes error.message, "make a picture for each bank with `bank:`"
    end
  end

  # A game with no picture of several banks is told what any game is told.
  def test_a_refusal_in_a_game_of_no_pictures_of_several_banks_says_nothing_of_them
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |_pack|
        9.times { |n| sprite SceneColorLists.declare_full_picture(self, n), at: [n * 8, 80] }
      end
      built = program.copy.tap { |copy| copy.console = :snes }
      error = assert_raises(SNES::LoweringError) { SNES.new.build(built) }

      assert_includes error.message, "use fewer colours in those pictures"
      refute_includes error.message, "banks:"
    end
  end

  # A game of the pose :mixed (banks 1 and 3), a pose of the frame of bank 1 told banks 1 and 2, one
  # of the frame of bank 2 told banks 2 and 3, and +pictures+ pictures of fifteen colours each that
  # no other shares, all shown, built for the Super Nintendo.
  private def banked_poses_beside(folder, pictures:)
    program = game_of(folder) do |pack|
      { mixed: [IN_TWO_BANKS, [1, 3]], near: [IN_BANK_1, [1, 2]], far: [IN_BANK_2, [2, 3]] }.each_with_index do |(name, told), at|
        frame, banks = told
        image name, tiles: pack[:video], frame: pack[:frames].frame(frame, layout: FRAME), origin: ORIGIN,
                    colors: pack[:palette], banks: banks
        sprite name, at: [40 + (at * 24), 40]
      end
      pictures.times { |n| sprite SceneColorLists.declare_full_picture(self, n), at: [n * 8, 80] }
    end
    program.copy.tap { |built| built.console = :snes }
  end
end
