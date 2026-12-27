# frozen_string_literal: true

require "test_helper"

# `chip_song` and `chip_effect`: music and an effect taken from an old game, as writes to a sound
# chip. A game names them once, and the chip the data was written for; every console but the PC plays
# the recording the writes make, which is what the interpreter plays here. The card's own play is held
# to it in test/lowering/dos/.
class TestChipSounds < Minitest::Test
  # A held tone on channel 0: a quiet modulator, a carrier at full level, then the key down for
  # a seventh of a second.
  SONG = [
    [0x20, 0x21, 0], [0x23, 0x21, 0], [0x40, 0x3f, 0], [0x43, 0x00, 0], [0x60, 0xf0, 0], [0x63, 0xf0, 0],
    [0x80, 0x0f, 0], [0x83, 0x0f, 0], [0xa0, 0x41, 0], [0xb0, 0x32, 100], [0xb0, 0x12, 0]
  ].freeze

  PING = {
    ticks_per_second: 140, block: 4, pitches: [0x41, 0x44, 0x48, 0],
    instrument: { modulator: { character: 0x21, level: 0x3f, attack: 0xf0, sustain: 0x0f, wave: 0 },
                  carrier: { character: 0x21, level: 0x00, attack: 0xf0, sustain: 0x0f, wave: 0 } }
  }.freeze

  def test_a_song_plays_as_the_recording_of_its_log
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      tune = chip_song :tune, chip: :adlib, writes: SONG, ticks_per_second: 700
      tune.play(loop: true)
      game_loop { wait_vblank }
    end
    sample = b.program.walk.find { |node| node.kind == :sample }

    assert_in_delta 3150, sample.bytes.bytesize, 2
    assert_equal 22_050, sample.rate
    assert_equal SONG, sample.chip_log.writes.map(&:to_a)
    i = game_player.run(b.program, max_steps: 2000)
    assert_operator i.audio.count { |e| e == [:sample, :tune] }, :>, 1, "a looping song starts again where it ends"
  end

  def test_an_effect_plays_over_a_song
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      tune = chip_song :tune, chip: :adlib, writes: SONG, ticks_per_second: 700
      ping = chip_effect :ping, chip: :adlib, **PING
      tune.play(loop: true)
      ping.play
      game_loop { wait_vblank }
    end
    i = game_player.run(b.program, frames: 1)

    assert_equal [[:sample, :tune], [:sample, :ping]], i.audio.first(2)
    assert_includes i.active_samples, :tune # the Color has one recording voice, so what else sounds varies
  end

  def test_a_log_from_imf_bytes_is_the_same_song
    bytes = SONG.flat_map { |register, value, wait| [register, value, wait & 0xff, wait >> 8] }.pack("C*")
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      chip_song :tune, chip: :adlib, imf: bytes, ticks_per_second: 700
      game_loop { wait_vblank }
    end

    assert_equal SONG, b.program.walk.find { |node| node.kind == :sample }.chip_log.writes.map(&:to_a)
  end

  def test_a_song_needs_one_source
    b = Builder.new
    assert_raises(ArgumentError) { b.chip_song :tune, chip: :adlib, ticks_per_second: 700 }
    error = assert_raises(ArgumentError) { b.chip_song :tune, chip: :adlib, writes: SONG, imf: "xxxx", ticks_per_second: 700 }
    assert_match(/writes:/, error.message)
  end

  def test_a_song_names_its_chip
    error = assert_raises(ArgumentError) { Builder.new.chip_song :tune, writes: SONG, ticks_per_second: 700 }

    assert_match(/needs chip:.*:adlib/m, error.message)
  end

  def test_an_effect_names_its_chip
    error = assert_raises(ArgumentError) { Builder.new.chip_effect :ping, **PING }

    assert_match(/needs chip:.*:adlib/m, error.message)
  end

  def test_a_chip_that_is_not_known_is_refused
    song = assert_raises(ArgumentError) { Builder.new.chip_song :tune, chip: :sid, writes: SONG, ticks_per_second: 700 }
    effect = assert_raises(ArgumentError) { Builder.new.chip_effect :ping, chip: :sid, **PING }

    [song, effect].each { |error| assert_match(/:sid.*:adlib/m, error.message) }
  end

  # The names that had the chip in them are gone, with no aliases.
  def test_the_names_that_named_the_chip_are_not_verbs
    %w[song effect].each { |kind| refute_respond_to Builder.new, "adlib_#{kind}" }
  end

  def test_a_game_without_a_log_has_a_plain_sample
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      sample :s, pcm: [1, -1], rate: 8000
      game_loop { wait_vblank }
    end

    assert_nil b.program.walk.find { |node| node.kind == :sample }.chip_log
  end
end
