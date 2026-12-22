# frozen_string_literal: true

require "test_helper"

# A blank that comes while the runtime holds the sound unit's mailboxes leaves its mark owed, and
# the end of the held section sends it at once (SNES::Runtime::SoundProgram, "One command at a
# time" and .emit_free). The checked run (SoundStamps#words_sent_within_blank_work?) admits that
# send, which comes after the blank's interrupt, and only that one: how long the held section
# took is a question of what the lowering costs and not a timing fault, so it is not asked.
#
# The cartridge here makes the blank land in a held section on purpose: a request sent at a row
# just before the frame ends (`sent_after_rows:`) is sent by the timed interrupt, which holds the
# mailboxes while it does, and the row the blank begins at is the next one. Where that lands is
# the console's own timing, so the test reads off the run which blanks took the owed send and
# fails if none did, rather than trusting a number.
#
# The nearest wrong cartridge is the same game built with the owed send moved past the end of the
# held section: the mailboxes are let go first and the marks are sent after. It plays the same
# sound, and the order of arrivals refuses it.
class TestSNESOwedSends < Minitest::Test
  # The nearest-wrong build stands in for a method of the lowering while it builds.
  runs_on_the_main_ractor!

  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  WAKES = Rational(8000, 96)
  FRAMES = 150

  # The last row of the frame the timed interrupt can be asked for: the blank begins at the next.
  LAST_ROW = 261

  # What the nearest-wrong build changes while a cartridge is made, switched on per thread so the
  # interpreter and every other build in the process are left as they are.
  module NearestWrong
    # emit_free with the owed marks sent after the section's end: the hold is let go, the section
    # ends, and the send follows as a section of its own that no hold's arrivals name.
    module OwedSendPastTheEnd
      def emit_free(asm, memory, named = "rt_spc_free")
        return super unless Thread.current[:snes_wrong] == :owed_send_past_the_end

        asm.label("#{named}_owed")
        asm.stz(asm.abs(memory[SNES::Runtime::SoundProgram::BUSY]))
        asm.label("#{named}_done")
        super(asm, memory, "#{named}_late")
      end
    end
  end
  SNES::Runtime::SoundProgram.singleton_class.prepend(NearestWrong::OwedSendPastTheEnd)

  # The same wrong build with a busy loop of Thread.current[:snes_wrong_turns] turns put in front of
  # the owed send, so the marks a blank left owed go out late by as many turns, not a few
  # instructions. Where the mode is :owed_send_late_always the loop runs at the end of every hold,
  # owed marks or none: the calibrating game's, whose passes then tell how long a turn is.
  module OwedSendLate
    def emit_free(asm, memory, named = "rt_spc_free")
      mode = Thread.current[:snes_wrong]
      return super unless %i[owed_send_late owed_send_late_always].include?(mode)

      asm.label("#{named}_owed")
      asm.stz(asm.abs(memory[SNES::Runtime::SoundProgram::BUSY]))
      asm.label("#{named}_done")
      if mode == :owed_send_late
        asm.lda(asm.abs(memory[SNES::Runtime::SoundProgram::OWED]))
        asm.beq("#{named}_not_delayed")
      end
      asm.ldx(Thread.current[:snes_wrong_turns])
      asm.label("#{named}_delay")
      asm.dex
      asm.bne("#{named}_delay")
      asm.label("#{named}_not_delayed")
      super(asm, memory, "#{named}_late")
    end
  end
  SNES::Runtime::SoundProgram.singleton_class.prepend(OwedSendLate)

  # The turns of the busy loop that fill one frame, read off the emulator as the test runs: a
  # game whose every pass sends a command, with the loop at the end of its hold, takes
  # as many frames a pass as the loop's turns fill. A pass of +turns+ that takes +frames+ whole
  # frames holds more than frames - 1 frames' worth of turns and no more than +frames+.
  FIRST_CALIBRATING_TURNS = 1_024
  MOST_TURNS = 65_535 # what the loop's 16-bit counter holds
  LEAST_CALIBRATING_FRAMES = 10
  CALIBRATING_FRAMES = 300

  private def turns_a_frame
    turns = FIRST_CALIBRATING_TURNS
    8.times do
      frames = frames_a_pass(turns)
      return turns / (frames - 0.5) if frames >= LEAST_CALIBRATING_FRAMES

      turns = [frames <= 1 ? turns * 8 : turns * (LEAST_CALIBRATING_FRAMES + 2) / (frames - 1), MOST_TURNS].min
    end
    flunk "no number of turns made a pass of #{LEAST_CALIBRATING_FRAMES} frames"
  end

  private def frames_a_pass(turns)
    Thread.current[:snes_wrong] = :owed_send_late_always
    Thread.current[:snes_wrong_turns] = turns
    lead_in = VBlank.playthrough("calibrate") { wait frames: CALIBRATING_FRAMES }
    started = VBlank::Playthroughs::Playthrough.power_on_and_lead_in(calibrating_cartridge, lead_in: lead_in)
    (CALIBRATING_FRAMES.to_f / [started.game.var(:count), 1].max).round
  ensure
    Thread.current[:snes_wrong] = nil
    Thread.current[:snes_wrong_turns] = nil
  end

  # A game that sends a command every pass and counts its passes.
  private def calibrating_cartridge
    effects = { low: Score.new(tempo: 150, ticks_per_beat: 24, length: 4, plays_once: true,
                               parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4)])]) }
    last_row = LAST_ROW
    VBlank.build("CALIBRATE", console: :snes, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: WAKES
      list = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        list.play :low, sent_after_rows: last_row
        count = count + 1
        wait_vblank
      end
    end
  end

  # A chime asked for in the same pass as an effect sent at the last row of the frame, so the
  # blank has the chime's turn to send while the timed interrupt holds the mailboxes.
  private def program
    chime = lambda do |key, length|
      Score.new(tempo: 150, ticks_per_beat: 24, length: length, plays_once: true,
                parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: key), Score::Note.new(at: 1, key: :C5)])])
    end
    effects = { low: chime.call(:C4, 4), high: chime.call(:G5, 6) }
    last_row = LAST_ROW
    VBlank.game("OWED SENDS", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: WAKES
      list = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        if count % 3 == 1
          list.play :low
          list.play :high, sent_after_rows: last_row
        end
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  # A checked run that lets a test read the stamps it was held to.
  class Played < SNES::CheckedRun
    # Asked by this test, which reads the order the 65816's writes came in.
    def stamps_of_the_run = stamps
  end

  # The run's stamps, and the numbers of the blanks that sent turns.
  private def played(wrong: nil, turns: nil)
    Thread.current[:snes_wrong] = wrong
    Thread.current[:snes_wrong_turns] = turns
    run = Played.new
    run.run(program, frames: FRAMES)
    stamps = run.stamps_of_the_run
    [stamps, (1..FRAMES).select { |blank| stamps.words_span(blank) }]
  ensure
    Thread.current[:snes_wrong] = nil
    Thread.current[:snes_wrong_turns] = nil
  end

  # Half a frame late, the owed marks reach the sound unit a wake late and an effect starts a wake
  # late: the sound logs differ, and the checked run says the write was late, as the cause.
  def test_an_owed_send_half_a_frame_late_fails_the_checked_run_naming_the_late_write
    turns = (turns_a_frame / 2).round
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      played(wrong: :owed_send_late, turns: turns)
    end

    assert_match(/wrote the sound requests .* too late/, failure.message)
    assert_match(/sound log/, failure.message)
  end

  def test_a_blank_that_lands_in_a_held_section_sends_its_turns_at_the_owed_send
    stamps, blanks = played
    owed = blanks.select { |blank| stamps.words_sent_by_owed_mark?(blank) }

    refute_empty owed, "some blank came while the mailboxes were held"
    assert(blanks.all? { |blank| stamps.words_sent_within_blank_work?(blank) }, "every blank's turns were sent by the runtime's own paths")
  end

  # A counter written alone, its turns a send later, is one a wake can fall between.
  def test_a_held_blanks_counter_goes_with_its_turns
    stamps, blanks = played
    owed = blanks.select { |blank| stamps.words_sent_by_owed_mark?(blank) }

    refute_empty owed
    assert(owed.all? { |blank| stamps.counter_written_with_turn?(blank) })
  end

  def test_the_owed_send_moved_past_the_end_of_the_held_section_is_refused
    right, right_blanks = played
    owed = right_blanks.select { |blank| right.words_sent_by_owed_mark?(blank) }
    stamps, blanks = played(wrong: :owed_send_past_the_end)
    refused = blanks.reject { |blank| stamps.words_sent_within_blank_work?(blank) }

    refute_empty owed
    assert_equal owed, refused, "the blanks the right build sent at the owed send are the ones refused"
    assert(blanks.none? { |blank| stamps.words_sent_by_owed_mark?(blank) })
  end
end
