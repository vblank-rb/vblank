# frozen_string_literal: true

require "test_helper"

# `hold_frame`: the pass takes one more frame, and the screen shows the picture it shows now for
# that frame too. A port calls it where the original's own pass ran late, so the two keep step.
#
# Each game below draws one more white box a pass along a row, so the picture says how many passes
# have drawn, and notes what `frames_since_power_on` read on each pass.
class TestHoldFrame < Minitest::Test
  include SharedConstants

  BOX_GAP = 8   # Pixels from one box's left edge to the next's
  BOX_ROW = 10  # The row the boxes sit on
  FRAMES = 8
  WHITE = Color.resolve(:white)

  # A bitmap room drawing a box a pass, holding a frame at the start of each pass +held_on+ names.
  private def box_game(held_on: [])
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      clear_screen :black
      passes = 0
      x = 0
      seen = -1
      game_loop do
        hold_frame if held_on.include?(passes)
        seen = frames_since_power_on
        fill_rect x, BOX_ROW, 4, 4, :white
        x += BOX_GAP
        passes += 1
      end
    end
    b.finalize_program
    b.program
  end

  # A tiled room whose red square sprite steps BOX_GAP pixels right a pass, holding a frame at the
  # start of each pass +held_on+ names.
  private def sprite_game(held_on: [])
    b = Builder.new
    b.instance_eval do
      screen :tiled
      image(:square, "#" => :red) { Array.new(8) { "#" * 8 }.join("\n") }
      passes = 0
      square = sprite :square, at: [0, BOX_ROW]
      game_loop do
        hold_frame if held_on.include?(passes)
        square.x += BOX_GAP
        passes += 1
      end
    end
    b.finalize_program
    b.program
  end

  # Where the red square stands on each of FRAMES frames, by the step it is on.
  private def square_steps(program)
    steps = []
    run = game_player
    red = Color.resolve(:red)
    run.each_vblank do
      steps << (0..FRAMES + 1).find { |step| run.screen.pixel(step * BOX_GAP + 1, BOX_ROW + 1) == red }
    end
    run.run(program, frames: FRAMES)
    steps
  end

  # How many boxes the screen shows.
  private def boxes_shown(run)
    (0...FRAMES).count { |box| run.screen.pixel(box * BOX_GAP + 1, BOX_ROW + 1) == WHITE }
  end

  # The boxes shown on each of FRAMES frames, the passes the game made, and what each frame's pass
  # read of frames_since_power_on.
  private def played(program)
    shown = []
    clock = []
    run = game_player
    run.each_vblank do
      shown << boxes_shown(run)
      clock << run[:seen]
    end
    run.run(program, frames: FRAMES)
    [shown, run[:passes], clock]
  end

  def test_the_held_frame_shows_the_picture_of_the_frame_before
    plain, = played(box_game)
    held, = played(box_game(held_on: [2]))

    at = (0...FRAMES).find { |frame| plain[frame] != held[frame] }

    refute_nil at, "holding a frame changes what the screen shows"
    assert_equal held[at - 1], held[at], "the frame held shows the picture the frame before showed"
    assert_equal plain.first(at) + [plain[at - 1]] + plain[at...(FRAMES - 1)], held
  end

  def test_a_sprite_stands_still_for_the_held_frame
    plain = square_steps(sprite_game)
    held = square_steps(sprite_game(held_on: [3]))

    at = (0...FRAMES).find { |frame| plain[frame] != held[frame] }

    refute_nil at, "holding a frame changes where the sprite is shown"
    assert_equal plain.first(at) + [plain[at - 1]] + plain[at...(FRAMES - 1)], held
  end

  # Game code built by the plain Ruby compiler holds a frame too.
  def test_plain_ruby_holds_a_frame
    plain = compiled_passes(proc do
      screen :bitmap
      passes = 0
      game_loop { passes += 1 }
    end)
    held = compiled_passes(proc do
      screen :bitmap
      passes = 0
      game_loop do
        hold_frame if passes == 2
        passes += 1
      end
    end)

    assert_equal plain - 1, held
  end

  # The passes +game+ makes in FRAMES frames, built by the plain Ruby compiler.
  private def compiled_passes(game)
    block = VBlank::RubyCompiler.game_block(game, VBlank::RubyCompiler::Settings.new)
    game_player.run(VBlank::Cartridge::EvaluatedGame.new(block).program, frames: FRAMES)[:passes]
  end

  def test_a_pass_that_holds_a_frame_takes_two
    _, plain_passes, = played(box_game)
    _, held_passes, = played(box_game(held_on: [2, 4]))

    assert_equal plain_passes - 2, held_passes, "two held frames leave two passes fewer in the same frames"
  end

  def test_the_frames_since_power_on_count_the_held_frame
    _, _, plain = played(box_game)
    _, _, held = played(box_game(held_on: [2]))

    # The first frame reads nothing yet, so the steps are counted from the second.
    plain_steps = plain.drop(1).each_cons(2).map { |before, after| after - before }.reject(&:zero?)
    held_steps = held.drop(1).each_cons(2).map { |before, after| after - before }.reject(&:zero?)

    assert_equal [1], plain_steps.uniq
    assert_equal [2], held_steps.select { |step| step > 1 }, "the pass that held a frame reads two frames more"
  end
end
