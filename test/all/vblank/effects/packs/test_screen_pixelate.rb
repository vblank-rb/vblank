# frozen_string_literal: true

require "test_helper"

# The pixelate that walks — `pixelate_out`, `pixelate_in`, and the size a game can read to
# sequence a scene change.
#
# `pixelate` on its own sets a size where it is called; this pack walks that size over
# frames. Nothing is redrawn, so what a test looks at is the same drawing showing in
# bigger blocks as the frames pass, and as it was drawn again once the walk comes back.
class TestScreenPixelate < Minitest::Test
  private def program(&block)
    VBlank.game("FADES", consoles: %i[gba], plain_ruby: :compiled, &block)
         .program(console: :gba)
  end

  # A painted screen with nothing on a grid, so every size of block is a different
  # picture. `pixelate_out` is asked on frame +out_at+ and `pixelate_in` on frame +in_at+.
  private def painted_game(out_at: nil, in_at: nil, frames: nil, duration: nil)
    program do
      screen :bitmap
      frame = var :frame, 0
      game_loop do
        clear_screen :black
        9.times { |i| fill_rect 3 + (i * 25), 5 + (i * 13), 14, 9, %i[red green blue][i % 3] }
        12.times { |i| pixel 7 + (i * 19), 150 - (i * 11), :white }
        frame += 1
        pixelate_out frames: frames, duration: duration if frame == out_at
        pixelate_in if frame == in_at
      end
    end
  end

  # --- what it refuses and warns about ---

  def test_a_length_that_is_not_a_positive_whole_number_of_frames_is_refused
    error = assert_raises(ArgumentError) { painted_game(out_at: 2, frames: 0) }

    assert_match(/positive whole number of frames/, error.message)
    assert_raises(ArgumentError) { painted_game(out_at: 2, frames: 4, duration: 1) }
  end

  private def findings_for(program)
    VBlank::IR::Guardrails::Validator.new.run(program, autofix: false).warnings.map(&:check)
  end

  def test_pixelating_out_and_never_in_is_a_warning
    stuck = painted_game(out_at: 2)
    back = painted_game(out_at: 2, in_at: 50)

    assert_includes findings_for(stuck), :pixelated_out_never_in
    refute_includes findings_for(back), :pixelated_out_never_in
  end

  def test_a_walk_with_no_game_loop_is_a_warning
    no_frames = program do
      screen :bitmap
      clear_screen :red
      pixelate_out
      pixelate_in
      halt
    end

    assert_includes findings_for(no_frames), :pixelate_needs_game_loop
  end
end
