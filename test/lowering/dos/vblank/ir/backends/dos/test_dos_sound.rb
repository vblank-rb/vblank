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
      pass = 0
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
    # Its sound is on, for a beep that the frames played never come to.
    silent = program_of do
      screen :bitmap
      pass = 0
      game_loop do
        pass += 1
        beep 440 if pass == 1000
      end
    end
    quiet.run(silent, frames: 20)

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

  # A game that stops while a beep fades does not leave its key down: the fade goes on while it is stopped.
  def test_a_beep_struck_before_halt_still_lets_its_key_go
    program = program_of do
      screen :bitmap
      beep 440, volume: 15, decay: :fast
      halt
    end
    run = DOS::CheckedRun.new
    run.run(program, frames: 60)
    fnum, block = VBlank::Audio::OPL2.pitch_for(440.0)

    assert_equal [0xB0, (block << 2) | (fnum >> 8)], run.opl_writes.last.drop(1)
  end

  # A fast fade steps once every 64th of a second, and a frame of the taller screen is a little
  # longer than a 64th: its lines of dots, at the speed the card counts dots. The program counts a
  # fade in whole frames from the frame the beep is struck in, and takes every step a frame owes at
  # the retrace that ends it. So step n is at the first retrace by which n 64ths have gone by, and
  # one frame in this fade owes two steps.
  def test_a_fast_fade_at_sixty_frames_a_second_takes_every_step_it_owes
    program = VBlank.game("DOSGAME", consoles: %i[dos], variants: { dos: :mode_x }) do
      screen :bitmap
      pass = 0
      game_loop do
        pass += 1
        beep 440, volume: 15, decay: :fast if pass == 2
      end
    end.program(console: :dos)
    run = DOS::CheckedRun.new
    run.run(program, frames: 40)
    struck = run.opl_writes.find { |_, register, value| register == 0xB0 && value.anybits?(0x20) }.first
    fade = run.opl_writes.drop_while { |_, register, _| register != 0xA0 }.drop(2)

    assert_equal 15, fade.size, "fourteen lower levels and the key let go"
    card = VBlank::Console::DOSHardware
    frame_seconds = Rational(card::LINES_A_FRAME.fetch(:mode_x) * card::DOTS_A_LINE, card::DOT_CLOCK)
    due = (1..15).map { |step| (Rational(step, 64) / frame_seconds).ceil }

    assert_equal due, fade.map { |frame, _, _| frame - struck }
  end

  # Frames of the pass the beep is struck in that had gone by before it do not count toward its fade: struck at
  # the end of a pass of several frames, a fast fade has not stepped twice in the frame the pass ends.
  def test_a_beep_struck_at_the_end_of_a_long_pass_fades_from_the_strike
    program = program_of do
      screen :bitmap
      pass = 0
      work = 0
      game_loop do
        pass += 1
        repeat(SLOW_WORK) { work += 1 } if pass == 2
        beep 440, volume: 15, decay: :fast if pass == 2
      end
    end
    run = DOS::CheckedRun.new
    run.run(program, frames: 40)
    struck = run.opl_writes.find { |_, register, value| register == 0xB0 && value.anybits?(0x20) }.first
    fade = run.opl_writes.drop_while { |_, register, _| register != 0xA0 }.drop(2).map(&:first)

    assert_operator (1..5).map { |pass| run.frames_took(pass) }.max, :>, 2, "the pass was meant to take several frames"
    assert_operator fade.first, :>, struck
  end

  # Enough work to take a pass past two retraces.
  SLOW_WORK = 60_000

  # The frames setting up took are counted apart (Reference#frames_setting_up), so a beep with a fade struck
  # before the first wait fades in that first pass as the interpreter's does: the checked run stops at the
  # first pass the two disagree on.
  def test_a_beep_struck_in_a_slow_first_pass_fades_as_the_interpreter_does
    program = program_of do
      screen :bitmap
      work = 0
      repeat(SLOW_WORK) { work += 1 }
      beep 440, volume: 15, decay: :fast
      game_loop { nil }
    end
    run = DOS::CheckedRun.new
    run.run(program, frames: 20)
    struck = run.opl_writes.find { |_, register, value| register == 0xB0 && value.anybits?(0x20) }.first
    after_strike = run.opl_writes.drop_while { |_, register, _| register != 0xA0 }.drop(2)
    first_step = after_strike.find { |_, register, _| register == 0x43 }.first

    assert_operator first_step - struck, :<=, 2, "the fade moves on in the frame after the first pass ends"
    assert_operator run.setting_up_counted, :>, 1, "the first pass was meant to take several frames"
  end

  def test_a_program_that_never_fades_a_beep_is_wrong_when_the_run_lasted_long_enough_for_all_of_it
    effect = VBlank::Audio::Sound::Effect.new(frequency: 440, duty: :half, decay: :fast, volume: 4)
    entries = [[:enabled], [:beep, effect]]
    writes = (ChipWrites.for_entry(entries[0]) + ChipWrites.for_entry(entries[1])).each_with_index.map do |write, i|
      [i, write.register, write.value]
    end

    assert_nil ChipWrites.difference(entries, writes, frames_played: 3), "a fade has the next frames to happen in"
    assert_match(/fade made 0 of its 4 writes/, ChipWrites.difference(entries, writes, frames_played: 60))
  end

  def test_a_second_beep_while_the_first_fades_starts_again_at_its_own_volume
    program = program_of do
      screen :bitmap
      pass = 0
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
