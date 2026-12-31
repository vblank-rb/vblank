# frozen_string_literal: true

require "test_helper"

# A tick of the sound driver's timer that falls within samples of a blank. The sound program does
# the blank's work before the wake or after it, and a checked run counts the wake on the side the
# cartridge's stamps show (SNES::HeadlessRun#move_wake_at_blank). Notes with a shape step it at
# each blank, so a wake counted on the wrong side shows in their levels. A sound program that does
# the two in the wrong order, or looks for the blank long after its tick, is still told apart.
class TestSNESWakesAboutABlank < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  # Stands in a sound program wrong in one way, the one Thread.current[:snes_wrong_order] names:
  # :leaves_blank, where the look after a tick finds the blank's word and leaves it for after the
  # wake; :mixes_after, where the blank's work is done after the wake and not before it;
  # :looks_late, where the look comes 15 of the sound unit's samples after its tick.
  module WrongOrderAsm
    attr_writer :wrong_order

    # Turns of a loop of six of the program's cycles, 15 samples of 32 cycles each
    # (fullsnes, "SNES APU SPC700 CPU Overview").
    LATE_LOOK_TURNS = 80

    def label(name)
      @last_label = name
      super
      return unless @wrong_order == :looks_late && name == "turn_wake"

      mov :y, imm(LATE_LOOK_TURNS)
      super("planted_late_look")
      dec :y
      bne "planted_late_look"
    end

    def bne(target)
      super unless @wrong_order == :leaves_blank && @last_label == "turn_wake" && target == "turn_next_there"
    end

    def call(target)
      super unless @wrong_order == :mixes_after && %w[timer_wake wait_turn_there].include?(@last_label) && target == "blank_mixed_owed"
    end
  end

  module WrongOrder
    def emit_turn_taken(spc)
      if (wrong = Thread.current[:snes_wrong_order])
        spc.singleton_class.prepend(WrongOrderAsm)
        spc.wrong_order = wrong
      end
      super
    end
  end
  SNES::Runtime::SoundProgram.singleton_class.prepend(WrongOrder)

  private def game(rate)
    keys = %i[C4 E4 G4 C5]
    notes = (0...12).map { |i| Note.new(at: i * 4, key: keys[i % 4], length: 3) }
    part = Part.new(plays: :hit, envelope: { decay: 0.1, sustain: 0.5, release: 0.05 }, notes: notes)
    music = Score.new(tempo: 100, length: 48, parts: [part])
    VBlank.game("ABOUT A BLANK", consoles: %i[snes]) do
      sound_driver interrupts_per_second: rate
      instrument(:hit, pcm: [60, -60] * 3000, rate: 8000, note: :C4)
      tune = songs(:music, [music])
      pass = 0
      game_loop do
        pass += 1
        tune.play 0 if pass > 2
      end
    end.program(console: :snes)
  end

  # A square song and a sound effect asked every third pass, with no recording.
  private def plain_game
    beat = Part.new(notes: (0...12).map { |i| Note.new(at: i * 4, key: :C4, length: 3) })
    music = Score.new(tempo: 125, length: 48, parts: [beat])
    hiss = Part.new(plays: :noise, notes: [Note.new(at: 0, key: :C5, length: 2)])
    chime = Score.new(tempo: 125, length: 4, plays_once: true, parts: [hiss])
    VBlank.game("LATE LOOK", consoles: %i[snes]) do
      sound_driver interrupts_per_second: Rational(8000, 133)
      tune = songs(:music, [music])
      sfx = sound_effects(:sfx, { chime: chime })
      pass = 0
      game_loop do
        pass += 1
        tune.play 0 if pass > 2
        sfx.play :chime if pass % 3 == 0
      end
    end.program(console: :snes)
  end

  # At about one wake a frame a tick falls about a blank near frame 479.
  def test_a_wake_run_the_other_side_of_a_blank_is_counted_there
    run = SNES::CheckedRun.new.run(game(Rational(8000, 133)), frames: 500)

    assert_operator run.audio.size, :>, 0
  end

  # A tick is found no more than a few samples late, so a look that finds a blank's requests well
  # after the beat is the sound program's fault and the beat stands.
  def test_a_sound_program_that_looks_for_a_blank_long_after_its_tick_disagrees
    SNES::CheckedRun.new.run(plain_game, frames: 600)

    Thread.current[:snes_wrong_order] = :looks_late
    assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) { SNES::CheckedRun.new.run(plain_game, frames: 600) }
  ensure
    Thread.current[:snes_wrong_order] = nil
  end

  # At 100 wakes a second ticks fall about a blank by frame 7 and again near frame 489.
  def test_a_sound_program_that_takes_a_blank_and_a_wake_in_the_wrong_order_disagrees
    program = game(100)
    SNES::CheckedRun.new.run(program, frames: 500)

    { leaves_blank: 500, mixes_after: 10 }.each do |wrong, frames|
      Thread.current[:snes_wrong_order] = wrong
      error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement, wrong.to_s) { SNES::CheckedRun.new.run(game(100), frames: frames) }
      assert_match(/the mixer sounds/, error.message, wrong.to_s)
    ensure
      Thread.current[:snes_wrong_order] = nil
    end
  end
end
