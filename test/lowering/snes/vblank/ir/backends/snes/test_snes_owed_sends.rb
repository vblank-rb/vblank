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
  private def played(wrong: nil)
    Thread.current[:snes_wrong] = wrong
    run = Played.new
    run.run(program, frames: FRAMES)
    stamps = run.stamps_of_the_run
    [stamps, (1..FRAMES).select { |blank| stamps.words_span(blank) }]
  ensure
    Thread.current[:snes_wrong] = nil
  end

  def test_a_blank_that_lands_in_a_held_section_sends_its_turns_at_the_owed_send
    stamps, blanks = played
    owed = blanks.select { |blank| stamps.words_sent_by_owed_mark?(blank) }

    refute_empty owed, "some blank came while the mailboxes were held"
    assert(blanks.all? { |blank| stamps.words_sent_within_blank_work?(blank) }, "every blank's turns were sent by the runtime's own paths")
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
