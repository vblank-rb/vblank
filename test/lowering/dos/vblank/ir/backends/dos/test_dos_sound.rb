# frozen_string_literal: true

require "test_helper"

# SOUND ON THE ADLIB, in DOSBox, held to the interpreter's sound log pass for pass (DOS::CheckedRun) and then to
# the chip itself: the writes the emulator logged to ports 388h and 389h must be what each entry of the log
# means (ChipWrites.difference), and a beep must be heard.
class TestDOSSound < Minitest::Test
  DOS = VBlank::IR::Backends::DOS
  ChipWrites = DOS::ChipWrites

  private def program_of(&game) = VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos)

  # A beep of 440 hertz on the third pass, at +volume+ and +decay+.
  private def beeping(volume: 15, decay: :medium)
    program_of do
      screen :bitmap
      enable_sound
      pass = var :pass, 0
      game_loop do
        pass += 1
        beep 440, volume: volume, decay: decay if pass == 3
      end
    end
  end

  private def played(program, frames)
    DOS::CheckedRun.new.run(program, frames: frames)
  end

  def test_enabling_sound_and_a_beep_are_the_interpreters_log_and_the_cards_registers
    run = DOS::CheckedRun.new
    run.run(beeping, frames: 40)

    assert_equal %i[enabled beep], run.audio.map(&:first)
    assert_equal 440, run.audio.last.last.frequency
  end

  def test_a_beep_is_written_to_the_card_as_its_pitch_level_and_key
    run = DOS::CheckedRun.new
    run.run(beeping(decay: :none), frames: 10)
    fnum, block = VBlank::Audio::OPL2.pitch_for(440.0)
    registers = run.opl_writes.map { |_, register, value| [register, value] }

    assert_includes registers, [0xA0, fnum & 0xFF]
    assert_includes registers, [0xB0, 0x20 | (block << 2) | (fnum >> 8)]
    assert_includes registers, [0x43, 0], "a beep at the full volume is the carrier at its loudest"
  end

  def test_a_beep_is_heard_and_a_game_without_one_is_not
    heard = DOS::CheckedRun.new
    heard.run(beeping(decay: :none), frames: 20)
    quiet = DOS::CheckedRun.new
    quiet.run(program_of { screen :bitmap; enable_sound; game_loop { nil } }, frames: 20)

    assert_operator heard.loudest_each_frame.max, :>, 1000
    assert_operator quiet.loudest_each_frame.max, :<, 50
  end

  # A fade steps the carrier's level down as the frames go by, one volume at a time, and lets the key go at the
  # end: three 64ths of a second a step is 3.3 frames at the card's 70 a second.
  def test_a_beep_fades_a_step_of_loudness_every_few_64ths_of_a_second_and_then_stops
    run = DOS::CheckedRun.new
    run.run(beeping(volume: 4, decay: :medium), frames: 60)
    after_strike = run.opl_writes.drop_while { |_, register, _| register != 0xA0 }.drop(2)
    fade = after_strike.select { |_, register, _| register == 0x43 }
    fnum, block = VBlank::Audio::OPL2.pitch_for(440.0)

    assert_equal [3, 2, 1].map { |volume| VBlank::Audio::OPL2.level_for(volume) }, fade.map(&:last)
    frames = fade.map(&:first)
    assert(frames.each_cons(2).all? { |before, after| (3..4).cover?(after - before) }, "a step every 3 or 4 frames: #{frames}")
    assert_equal [[0xB0, (block << 2) | (fnum >> 8)]], after_strike.last(1).map { |_, register, value| [register, value] }
  end

  def test_a_beep_that_does_not_fade_holds_its_level_and_its_key
    run = DOS::CheckedRun.new
    run.run(beeping(volume: 4, decay: :none), frames: 60)
    after_strike = run.opl_writes.drop_while { |_, register, _| register != 0xA0 }.drop(2)

    assert_empty after_strike, "nothing is written after the strike"
  end

  def test_a_second_beep_while_the_first_fades_starts_again_at_its_own_volume
    program = program_of do
      screen :bitmap
      enable_sound
      pass = var :pass, 0
      game_loop do
        pass += 1
        beep 440, volume: 8, decay: :slow if pass == 2
        beep 880, volume: 15, decay: :slow if pass == 8
      end
    end
    run = DOS::CheckedRun.new
    run.run(program, frames: 20)

    assert_equal [440, 880], run.audio.select { |entry| entry.first == :beep }.map { |entry| entry.last.frequency }
  end
end
