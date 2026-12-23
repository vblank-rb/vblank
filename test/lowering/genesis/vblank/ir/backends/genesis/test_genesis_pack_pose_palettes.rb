# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "all/vblank/builder/test_pack_pose_bank_colors"

# The palettes of poses read from a data pack, each drawn in the bank its frame names, in the Genesis's
# own colour memory. A sprite facing frames of two banks follows both banks' lists; the game changes
# one and never the other. The pose of the bank never changed is cut in its list's order, as a sprite
# told `draw_with` that one list is, so the two share one of the console's four palettes.
class TestGenesisPackPosePalettes < Minitest::Test
  include PackPoseBankColorGames

  def test_a_followed_bank_the_game_never_changes_shares_a_palette_with_a_sprite_drawn_with_it
    other = see_through_first(OTHER)
    test = self
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        test.declare_poses_for(self, pack)
        colors :other, other
        facing = { first: :first, second: :second }
        turned = sprite :turned, at: [80, 40], facing: facing
        turned.draw_with(facing.values.map { |pose| colors_name_of(pose) }.uniq.to_h { |list| [list, list] })
        image :dot, width: 8, height: 8, places: Array.new(64, 2), colors: :palette_1
        sprite(:dot, at: [40, 40]).draw_with :palette_1
        recolor :palette_2, :other
      end
      colors = played(program, frames: 10)
      filled = (0...4).count { |line| colors[(line * 16) + 1, 15].any?(&:nonzero?) }

      assert_equal 2, filled, "palettes holding colours: one for bank 1's list, one for bank 2's"
    end
  end

  # Each bank of a picture with `banks:` takes room for its whole list, so the refusal says so and
  # says what helps: a picture for each bank. Pictures that find no palette after it are one way the
  # palettes run out.
  def test_a_picture_of_several_banks_is_named_where_the_pictures_after_it_find_no_palette
    assert_refusal_names_banked_picture(banked_pose_beside(pictures: 3, banked_last: false),
                                        "use fewer colours in the other pictures")
  end

  # The other way: the picture of several banks itself finds no palette for one of its banks.
  def test_a_picture_of_several_banks_is_named_where_it_finds_no_palette
    assert_refusal_names_banked_picture(banked_pose_beside(pictures: 3, banked_last: true),
                                        "draw with fewer lists of colours")
  end

  private

  def assert_refusal_names_banked_picture(program, fix)
    error = assert_raises(VBlank::BuildError) { VBlank::IR::Backends::Genesis.new.build(program) }

    assert_includes error.message, "each bank of :mixed keeps its whole list of colours"
    assert_includes error.message, "make a picture for each bank with `bank:`"
    assert_includes error.message, fix
  end

  # A game of the pose :mixed, of banks 1 and 3, and +pictures+ pictures of fifteen colours each
  # that no other shares, all shown, the pose declared after them where +banked_last+, built for
  # the Genesis.
  def banked_pose_beside(pictures:, banked_last:)
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        declare_banked = lambda do
          frame = pack[:frames].frame(IN_TWO_BANKS, layout: FRAME)
          image :mixed, tiles: pack[:video], frame: frame, origin: ORIGIN,
                        colors: pack[:palette], banks: [1, 3]
          sprite :mixed, at: [40, 40]
        end
        instance_exec(&declare_banked) unless banked_last
        pictures.times do |n|
          list = Array.new(15) { |i| Color.rgb((n * 4) + 2, (i % 8) * 4, (i / 8) * 16) }
          colors :"full_list#{n}", [:transparent] + list
          places = Array.new(64) { |i| 1 + (i % 15) }
          image :"full_picture#{n}", width: 8, height: 8, colors: :"full_list#{n}", places: places
          sprite :"full_picture#{n}", at: [n * 8, 80]
        end
        instance_exec(&declare_banked) if banked_last
      end
      program.copy.tap { |built| built.console = :genesis }
    end
  end

  # The 64 words of the console's colour memory after +frames+ of +program+ built as a cartridge.
  def played(program, frames:)
    genesis = program.copy.tap { |copy| copy.console = :genesis }
    rom = VBlank::Console.for(:genesis).builder.cartridge_for(genesis, title: "POSES")
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "game.gen") do |core|
      frames.times { core.run_frame }
      core.cram.unpack("v*")
    end
  end

  # +colors+ as a `colors` list, its first place see-through.
  def see_through_first(colors) = colors.each_with_index.map { |color, at| at.zero? ? :transparent : color }
end
