# frozen_string_literal: true

require "test_helper"

# Which routine gets the quick memory when two routines the frame calls both do more work a byte than the frame's own
# body, and there is room for one. The one that does more work a byte must win, not the one the frame reaches first
# (Placement#frame_among).
class TestFramePlacementByDensityOrder < Minitest::Test
  # +mild+ is called first and is large for the little it repeats; +hot+ is called second and is a counted loop that
  # does far more work a byte. The ballast routine is kept in quick memory and takes room as it grows.
  private def program_with_two_routines(ballast: 0)
    # Rounds of 50 written out beside the few left over: a count above 64 would be one loop.
    ballast_rounds, ballast_rest = ballast.divmod(50)
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap
      clear_screen :black
      total = 0
      other = 0
      cold = 0
      spare = 0
      if ballast.positive?
        func(:ballast, fast: true) do
          ballast_rounds.times { |round| 50.times { |step| spare = spare ^ ((round * 50) + step + 5) } }
          ballast_rest.times { |step| spare = spare ^ ((ballast_rounds * 50) + step + 5) }
        end
      end
      func(:mild) do
        repeat(2) { 40.times { |n| other = (other ^ (n + 3)) + 1 } }
      end
      func(:hot) do
        total = 0
        repeat(60) { |i| 20.times { |n| total = (total ^ (i + n)) + 1 } }
      end
      game_loop do
        wait_vblank
        call :mild
        call :hot
        call :ballast if ballast.positive? && pressed(:start)
        if pressed(:select)
          12.times { |round| 50.times { |step| cold = cold ^ ((round * 50) + step + 3) } }
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  private def lowered(program)
    backend = GBA.new
    backend.lower(program)
    backend
  end

  # The routines that are in quick memory with their body, or a piece of it, with +ballast+ statements of ballast.
  # A routine too big for the room is cut into pieces and its small shell is kept, so only a body counts.
  private def placed_with(ballast)
    report = lowered(program_with_two_routines(ballast: ballast)).iwram_report
    report.funcs.select { |name| report.sizes.fetch(name) > SHELL_BYTES }.filter_map { |name| name.to_s[/(mild|hot)\z/]&.to_sym }.uniq
  rescue GBA::QuickMemoryFull
    []
  end

  # Bigger than the call a cut routine leaves behind, smaller than any body here.
  SHELL_BYTES = 100

  # The most statements the ballast routine can have.
  MOST_BALLAST = 4000

  # The least ballast that leaves room for only one of the two, found by halving: the more ballast, the fewer of the
  # two fit.
  private def least_ballast_leaving_one
    low = 1
    high = MOST_BALLAST
    while low < high
      middle = (low + high) / 2
      placed_with(middle).size < 2 ? high = middle : low = middle + 1
    end
    low
  end

  def test_the_routine_that_does_more_work_a_byte_wins_though_the_frame_reaches_it_second
    ballast = least_ballast_leaving_one
    placed = placed_with(ballast)

    assert_equal 1, placed.size, "the room holds one of the two, not both and not neither"
    assert_equal [:hot], placed
  end
end
