# frozen_string_literal: true

require "test_helper"
require "stringio"

# What `pixelate` over a painted screen costs the PlayStation, read from where Beetle PSX says the
# time went. The chip has no mosaic, so the blocks are copies inside video RAM, made as the screen
# is shown: a row of the picture for each row of blocks, its pixels spread across their blocks, and
# those rows copied down. Blocks of two or three pixels are the dearest: about one and a half
# screenfuls of pixels copied, in some 400 copies at two and some 530 at three, which takes the
# chip under one and a third times as long as the one screenful a moved camera copies. No source
# was found for how an original game on this console made a mosaic, so the budget is what this way
# of drawing needs.
class TestPS1PaintedBlocksCost < Minitest::Test
  # The routines that work out the copies, and the one that writes each into the draw list (which
  # nothing else in these games uses).
  BLOCK_WORK = /\Art_paint_(blocks|view_page)|\Art_draw_command_4/

  # The dearest sizes: they copy the most pixels, and 3 makes the most copies.
  SIZES = [2, 3].freeze

  # The budget for the chip: the copies, against one screen copied for a camera that moves. A
  # camera a pixel off adds only the two thin strips it leaves bare.
  def test_the_blocks_take_the_chip_about_one_and_a_third_screen_copies
    still = profiled(nil).gpu_share
    screen_copy = profiled(nil, camera: 8).gpu_share - still
    assert_operator screen_copy, :>, 0.05, "no copy of the screen was seen in the chip's time"

    SIZES.product([nil, 1]).each do |size, camera|
      blocks = profiled(size, camera: camera).gpu_share - still
      assert_operator blocks, :>, screen_copy / 2, "no blocks of #{size} were seen in the chip's time"
      assert_operator blocks, :<, screen_copy * 1.35,
                      "blocks of #{size}, camera #{camera.inspect}, took the chip #{blocks.round(4)} of each frame"
    end
  end

  # The processor works out where each copy goes and touches no pixel: up to some 530 copies,
  # under an eighteenth of a frame, and a pass a frame is kept.
  def test_the_blocks_take_the_processor_under_an_eighteenth_of_a_frame
    SIZES.each do |size|
      result = profiled(size)

      assert_equal({ 1 => 20 }, result.passes_by_frames, "blocks of #{size}")
      work = block_share(result)
      assert_operator work, :>, 0.02, "no copies of blocks of #{size} were worked out"
      assert_operator work, :<, 1.0 / 18, "blocks of #{size} took the processor #{work.round(4)} of each frame"
    end
  end

  def test_blocks_of_one_pixel_copy_nothing
    result = profiled(1)

    assert_equal({ 1 => 20 }, result.passes_by_frames)
    assert_equal 0, block_share(result), "blocks of one pixel made copies of the page"
    assert_in_delta profiled(nil).gpu_share, result.gpu_share, 0.005
  end

  # +camera+ is how far across the camera is, or nil for a game that moves none.
  private def game_in_blocks(size, camera:)
    VBlank.game("BLOCKS COST", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      game_loop do
        clear_screen :blue
        fill_rect 100, 70, 40, 20, :red
        camera camera, 0 if camera
        pixelate size if size
      end
    end
  end

  private def profiled(size, camera: nil)
    game = game_in_blocks(size, camera: camera)
    rom = game.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)
    rom.profile(out: StringIO.new, frames: 20)
  end

  private def block_share(result) = result.runtime.select { |spent| spent.routine.to_s.match?(BLOCK_WORK) }.sum(&:share)
end
