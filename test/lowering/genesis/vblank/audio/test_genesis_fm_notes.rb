# frozen_string_literal: true

require "test_helper"
require "fm_note_tests"

# The same notes on the Genesis, where each play takes a voice of the FM chip, so the note before
# rings on beside the next where the other consoles cut it off.
#
# A struck note of the chip is not heard to fade out smoothly. The YM2612's output takes an uneven
# step as its wave crosses zero (the "ladder effect", which Genesis Plus GX's ym2612.c imitates for
# the console's chip), so a note leaves a faint tone of one level until its envelope is so low that
# the operator's output is nought, and only then is silent. An operator's output is 13 bits and a
# sign, and each 6 decibels of envelope takes a bit: 13 of them leave nothing.
class TestGenesisFMNotes < Minitest::Test
  include FMNoteTests

  SILENT_DECIBELS = 13 * 6.0

  # The frame the note that is heard to its end is asked for on.
  STRUCK_AT = 2

  # How far off, by ratio, the chip's nearest decay rate can be from the time a game asks
  # (TestFMSoundOnTheChip#test_the_nearest_rate_is_never_further_off_than_this).
  RATE_ERROR = 1.19

  # A bell at the note its settings are made at, where `rings` is the time it falls all the levels
  # of its recording by (TwoOperatorSound::FALL_DECIBELS). The chip goes on falling to
  # SILENT_DECIBELS at the same rate, which the settings give the time of.
  def test_a_struck_note_ends
    bell = VBlank::Audio::TwoOperatorSound::BUILT_IN[:bell]
    seconds = bell.rings * SILENT_DECIBELS / VBlank::Audio::TwoOperatorSound::FALL_DECIBELS
    program = VBlank.game("ENDS", consoles: %i[genesis]) do
      sound = instrument :bell, fm: :bell
      frame = 0
      game_loop do
        frame += 1
        sound.play :C5 if frame == STRUCK_AT
      end
    end.program(console: :genesis)
    a_frame_seconds = program.described_console.frame_seconds
    earliest, latest = [seconds / RATE_ERROR, seconds * RATE_ERROR].map { |at| STRUCK_AT + (at / a_frame_seconds).round }
    heard = VBlank::Diagnostics::SoundRecording.of(program, on: :cartridge, frames: latest + 40)
    a_frame = heard.rate * a_frame_seconds
    level = ->(from, count) { level_of(heard.samples[(from * a_frame).to_i, (count * a_frame).to_i]) }

    assert_operator level.call(earliest - 8, 4), :>, 50, "the note ends early"
    assert_operator level.call(latest + 6, 20), :<, 20, "the note rings on"
  end

  private def bell_play?((kind, _, who, hz)) = kind == :voice && who == :bell && hz.positive?
end
