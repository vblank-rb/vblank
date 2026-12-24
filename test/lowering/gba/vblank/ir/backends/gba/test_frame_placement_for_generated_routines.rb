# frozen_string_literal: true

require "test_helper"

# Which code gets the console's quick memory when the build itself made a routine that loops every frame, a sort of
# sprites, and the game loop's body is large and mostly code a frame never reaches. The build wrote the sort, so the
# program holds no lines of it to count; its work is read off the verb that made it (Placement#static_work). With
# room for one, the sort must win, since it does the frame's work and the body's bytes buy almost nothing.
class TestFramePlacementForGeneratedRoutines < Minitest::Test
  Placement = VBlank::IR::Backends::GBA::Placement

  SPRITES = 3

  # A game with +SPRITES+ sprites drawn in order of their bottoms, and a loop body with +cold_statements+ lines
  # behind a test that is never true. +filler+ takes that many bytes of the quick memory first.
  private def program_with_sorter(cold_statements: 600, filler: nil, scenes: false)
    # Rounds of 50 written out, since a count above 64 would be one loop.
    cold_rounds, cold_rest = cold_statements.divmod(50)
    builder = Builder.new
    builder.instance_eval do
      screen :tiled
      image(:red, "#" => :red) { "################\n" * 16 }
      things = Array.new(SPRITES) { |n| sprite :red, at: [(n * 9) % 220, 8 + (n * 5) % 120] }
      draw_in_order(*things)
      cold = 0
      flag = 0
      list :filler, capacity: filler, width: :byte, fast: true if filler
      # `var`: nothing writes it, and a plain number would be a constant.
      where = var :where, 0
      if scenes
        scene(:title) { cold += 1 }
        scene(:play) { cold += 2 }
      end
      game_loop do
        wait_vblank
        call({ 0 => :title, 1 => :play }, number: :where) if scenes
        if pressed(:select)
          cold_rounds.times { |round| 50.times { |step| cold = cold ^ ((round * 50) + step + 3) } }
          cold_rest.times { |step| cold = cold ^ ((cold_rounds * 50) + step + 3) }
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  private def lowered(program, **opts)
    backend = GBA.new(**opts)
    backend.lower(program)
    backend
  end

  # Room for the loop's body and not for the sort as well, so the build must choose.
  private def room_for_the_loop_or_sort(scenes: false)
    sizes = lowered(program_with_sorter(scenes: scenes)).iwram_report.sizes
    sort = sizes.keys.find { |name| name.to_s.match?(/\A__draw_order_\d+__sort\z/) }
    flat = lowered(program_with_sorter(scenes: scenes), fast_code: false)
    program_with_sorter(scenes: scenes, filler: flat.iwram_report.free_bytes - sizes.fetch(Placement::FRAME_ROUTINE) - (sizes.fetch(sort) / 2))
  end

  def test_the_sort_is_kept_ahead_of_a_loop_body_that_mostly_does_not_run
    funcs = lowered(room_for_the_loop_or_sort).iwram_report.funcs

    assert(funcs.any? { |name| name.to_s.match?(/\A__draw_order_\d+__sort\z/) }, "the sort is not in quick memory")
    refute_includes funcs, Placement::FRAME_ROUTINE
  end

  def test_the_sort_is_kept_ahead_of_a_loop_body_in_a_game_of_scenes
    funcs = lowered(room_for_the_loop_or_sort(scenes: true)).iwram_report.funcs

    assert(funcs.any? { |name| name.to_s.match?(/\A__draw_order_\d+__sort\z/) }, "the sort is not in quick memory")
    refute_includes funcs, Placement::FRAME_ROUTINE
  end
end
