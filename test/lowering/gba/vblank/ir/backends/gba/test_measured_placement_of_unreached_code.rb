# frozen_string_literal: true

require "test_helper"
require "stringio"

# Code a measuring build never saw run, and a big routine it saw doing next to nothing.
#
# The build plays the game with nobody at the controls, so a game that waits for a button never
# reaches what the button leads to. That code still belongs in the quick memory where there is
# room, and ahead of a routine that runs almost none of its own code each frame
# (Placement#ranked_by_measured_playing).
class TestMeasuredPlacementOfUnreachedCode < Minitest::Test
  include EmulatorSupport

  Placement = VBlank::IR::Backends::GBA::Placement

  def setup
    require_emulator!
  end

  # +:menu+ is a big routine of which a frame runs a few instructions. +:think+ is a big one too,
  # which works through most of a frame, and only on a press the measuring never makes.
  private def game(filler: nil, scenes: false)
    VBlank.game("MPUC", consoles: %i[gba], code: "MPUC", maker: "01") do
      screen :bitmap
      clear_screen :black
      total = 0
      state = 0
      list :filler, capacity: filler, width: :byte, fast: true if filler
      func(:menu) do
        repeat(4) { |i| total += i }
        if total == 123_456
          draw_text "A LINE OF WORDS NOBODY READS NO 0", 0, 0, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 1", 0, 8, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 2", 0, 16, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 3", 0, 24, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 4", 0, 32, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 5", 0, 40, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 6", 0, 48, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 7", 0, 56, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 8", 0, 64, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 9", 0, 72, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 10", 0, 80, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 11", 0, 88, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 12", 0, 96, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 13", 0, 104, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 14", 0, 112, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 15", 0, 120, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 16", 0, 128, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 17", 0, 136, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 18", 0, 0, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 19", 0, 8, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 20", 0, 16, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 21", 0, 24, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 22", 0, 32, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 23", 0, 40, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 24", 0, 48, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 25", 0, 56, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 26", 0, 64, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 27", 0, 72, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 28", 0, 80, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 29", 0, 88, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 30", 0, 96, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 31", 0, 104, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 32", 0, 112, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 33", 0, 120, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 34", 0, 128, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 35", 0, 136, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 36", 0, 0, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 37", 0, 8, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 38", 0, 16, :white
          draw_text "A LINE OF WORDS NOBODY READS NO 39", 0, 24, :white
        end
      end
      func(:think) do
        repeat(3_000) { |i| total = total ^ i }
        if total == 654_321
          draw_text "A LINE ONLY A PRESS SHOWS NO 0", 0, 0, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 1", 0, 8, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 2", 0, 16, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 3", 0, 24, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 4", 0, 32, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 5", 0, 40, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 6", 0, 48, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 7", 0, 56, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 8", 0, 64, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 9", 0, 72, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 10", 0, 80, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 11", 0, 88, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 12", 0, 96, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 13", 0, 104, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 14", 0, 112, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 15", 0, 120, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 16", 0, 128, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 17", 0, 136, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 18", 0, 144, :white
          draw_text "A LINE ONLY A PRESS SHOWS NO 19", 0, 152, :white
        end
      end
      func(:wait_for_press) do
        if pressed(:a)
          call :think
        end
      end

      if scenes
        scene(:title) do
          call :menu
          state = 1 if pressed(:start)
        end
        scene(:playing) do
          call :menu
          call :wait_for_press
        end
        game_loop do
          wait_vblank
          call({ 0 => :title, 1 => :playing }, number: :state)
        end
      else
        game_loop do
          wait_vblank
          call :menu
          call :wait_for_press
          fill_rect 0, 0, 40, 8, :green
        end
      end
    end
  end

  private def built(profile:, **how)
    game(**how).build_rom(out: StringIO.new, err: StringIO.new, profile: profile).built.placement
  end

  private def kept(placement) = placement.funcs + placement.scenes.values.flatten

  # Room for +:menu+ or for +:think+ beside every other routine, and not for both: the room every
  # routine would take, less half of the smaller of the two.
  private def filler_leaving_room_for_one_big_routine(scenes: false)
    unfilled = built(profile: false, scenes: scenes)
    sizes = unfilled.sizes
    unfilled.free_bytes + unfilled.code_bytes - sizes.values.sum + (sizes.values_at(:menu, :think).min / 2)
  end

  def test_code_a_measuring_never_reached_is_kept_where_there_is_room
    placement = built(profile: true)

    assert_equal :measurement, placement.chosen_from
    assert_includes kept(placement), :think
  end

  def test_code_never_reached_is_kept_ahead_of_a_big_routine_that_ran_little_of_itself
    placement = built(filler: filler_leaving_room_for_one_big_routine, profile: true)

    assert_includes kept(placement), :think
    refute_includes kept(placement), :menu
  end

  def test_a_game_with_scenes_keeps_what_its_measuring_never_reached
    placement = built(scenes: true, filler: filler_leaving_room_for_one_big_routine(scenes: true), profile: true)

    assert_includes kept(placement), :think
    refute_includes kept(placement), :menu
  end
end
