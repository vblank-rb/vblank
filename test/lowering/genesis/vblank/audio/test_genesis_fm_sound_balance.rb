# frozen_string_literal: true

require "test_helper"

# How loud the built-in `fm:` sounds are beside each other on the Genesis, held to the recordings
# the other consoles play, which are the sounds as they were settled. Each is heard off the
# cartridge for half a second from where it starts.
#
# A struck sound is at the chip's full level, so no setting brings one up beside the others: how
# far the four struck ones stand apart from their recordings' balance is what their waves give.
# A held sound can be turned down, in the chip's steps of level, and must not add to that.
class TestGenesisFMSoundBalance < Minitest::Test
  # One step of an operator's total level (the YM2612 manual): as near as a level can be set.
  CHIP_LEVEL_STEP_DECIBELS = 0.75

  STRUCK = %i[bell bass electric_piano ping].freeze
  HELD = %i[organ strings].freeze

  def test_a_held_sound_stands_beside_a_struck_one_as_its_recording_does
    assert_in_delta 0, apart(:organ) - apart(:bell), CHIP_LEVEL_STEP_DECIBELS
  end

  def test_no_held_sound_stands_further_from_its_recording_than_the_struck_ones_do
    struck = STRUCK.map { |name| apart(name) }
    room = (struck.min - CHIP_LEVEL_STEP_DECIBELS)..(struck.max + CHIP_LEVEL_STEP_DECIBELS)

    HELD.each { |name| assert_includes room, apart(name), "#{name} beside the struck sounds, in decibels" }
  end

  # How many decibels louder +name+ is on the chip than its recording is.
  private def apart(name) = 20 * Math.log10(loudness_on_chip(name) / loudness_recorded(name))

  private def game(name)
    VBlank.game("BALANCE", consoles: %i[gba genesis]) do
      sound = instrument :it, fm: name
      frame = 0
      game_loop do
        frame += 1
        sound.play :C4 if frame == 4
      end
    end
  end

  private def loudness_on_chip(name)
    program = game(name).program(console: :genesis)
    heard = VBlank::Diagnostics::SoundRecording.of(program, on: :cartridge, frames: 60)
    a_frame = heard.rate * program.described_console.frame_seconds
    start = heard.samples.each_index.find { |at| at > 3 * a_frame && heard.samples[at].abs > 1500 }
    spread(heard.samples[start, heard.rate / 2])
  end

  private def loudness_recorded(name)
    sample = game(name).program(console: :gba).walk.find { |node| node.kind == :sample }
    speed = VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(:C4).fdiv(VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(sample.note || :C4))
    bytes = sample.bytes.unpack("c*")
    spread((0...(sample.rate / 2)).filter_map { |at| bytes[(at * speed).floor % bytes.size] })
  end

  private def spread(part)
    middle = part.sum.fdiv(part.size)
    Math.sqrt(part.sum { |v| (v - middle)**2 } / part.size)
  end
end
