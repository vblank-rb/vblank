# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

# SAVES IN A FLAT DOS BUILD (Runtime::Flat, "The timer during a call"): the save file is read and written by a call back to
# real mode while the game plays, with the program's own timer running and the Sound Blaster's line open. These hold what a
# call must leave as it found it: the timer's count (so the game is not slowed by its saves), the sound (so it goes on
# through them), and the cost of a call, a budget of DOSBox's cycles with its reason.
class TestDOSFlatSaves < Minitest::Test
  DOS = VBlank::IR::Backends::DOS
  FRAME_CYCLES = 359_200

  private def saving_game(variant, saves: true, sound: false)
    variants = { dos: variant }
    VBlank.game("FLATSAVE", consoles: %i[dos], variants: variants) do
      screen :bitmap
      enable_sound if sound
      best = save_var :best, 5
      pass = var :pass, 0
      loop_pcm = ([100] * 8 + [-100] * 8) * 40 if sound
      music = sample :music, pcm: loop_pcm, rate: 8000 if sound
      game_loop do
        pass += 1
        music.play(loop: true) if sound && pass == 3
        best += 2 if saves
      end
    end
  end

  # The passes the game had made after +frames+ frames, read from the running program.
  private def passes_after(game, frames)
    built = DOS.new.build(game.program(console: :dos))
    Dir.mktmpdir("dos-flat-saves") do |dir|
      path = File.join(dir, "GAME.EXE")
      built.write(path)
      probe = VBlank::Diagnostics::DOSProbe.new(path, hold: false)
      probe.step(frames)
      passes = probe.read32(built.built.variables.fetch(:pass))
      probe.close
      passes
    end
  end

  def test_a_game_that_saves_every_pass_is_not_slowed_by_its_saves
    frames = 90
    sixteen_bit = passes_after(saving_game(:sixteen_bit), frames)
    flat = passes_after(saving_game(:none), frames)

    assert_operator sixteen_bit, :>, frames / 2
    assert_in_delta sixteen_bit, flat, 3, "the timer's ticks that came during a save were counted"
  end

  # The drawing routines hold the picture's selector in ES from one pixel to the next, and a call
  # back to real mode loads the segment registers again. So a save, made as the game starts and in
  # a pass, must leave ES as it found it.
  def test_a_game_that_saves_draws_its_pixels_after_each_save
    game = VBlank.game("FLATDRAW", consoles: %i[dos], variants: { dos: :none }) do
      screen :bitmap
      best = save_var :best, 5
      pass = var :pass, 0
      game_loop do
        pass += 1
        best += 2 if pass == 3
        pixel pass, 10, :red
      end
    end
    run = DOS::CheckedRun.new
    run.run(game.program(console: :dos), frames: 8)

    assert_equal 7, run[:best]
  end

  def test_a_recording_goes_on_sounding_through_saves
    run = DOS::CheckedRun.new
    run.run(saving_game(:none, sound: true).program(console: :dos), frames: 60)

    assert_operator run.loudest_each_frame[40..59].max, :>, 1000, "the card's line was let through again after each call"
  end

  # A pass that changes the save pays one call back to real mode, which makes the file's whole write (open, move, write and
  # shut; make, write and shut the first time) in one trip: two switches of the processor's mode, and the masks of the two
  # interrupt controllers set twice, which are port writes. DOSBox's cycles for it were measured at about 280 a pass over a
  # game that does not save, against about 60 in the 16-bit build, where DOS is called without
  # leaving the mode. DOSBox answers DOS's calls itself and counts none of DOS's own work or the
  # disk's time, so this is the program's side of a save only: a real machine adds the disk. The
  # budget is a fifth above the measure, rounded up. A game keeps its save in memory and writes it
  # at most once a pass, and only when something changed.
  def test_a_pass_that_saves_costs_under_its_budget_of_cycles_in_a_call_back_to_real_mode
    saving = cycles(saving_game(:none, saves: true))
    resting = cycles(saving_game(:none, saves: false))

    assert_operator saving - resting, :<, 350
    assert_operator saving - resting, :>, 100, "a pass that saves was not measured as one"
  end

  private def cycles(game)
    rom = game.build_rom(console: :dos, variant: :none, out: StringIO.new, err: StringIO.new, profile: false)
    (1 - rom.profile(out: StringIO.new, settle: 10, frames: 30).idle_share) * FRAME_CYCLES
  end
end
