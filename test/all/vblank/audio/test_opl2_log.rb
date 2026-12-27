# frozen_string_literal: true

require "test_helper"

# A log of AdLib register writes with waits, as a game gives it: what it is made of, how an effect is
# made from an instrument and a pitch byte for each tick, and the recording every console without the
# card plays.
class TestOPL2Log < Minitest::Test
  Log = VBlank::Audio::OPL2Log

  INSTRUMENT = {
    modulator: { character: 0x21, level: 0x3f, attack: 0xf0, sustain: 0x0f, wave: 0 },
    carrier: { character: 0x21, level: 0x00, attack: 0xf0, sustain: 0x0f, wave: 0 }
  }.freeze

  def test_a_log_counts_the_ticks_it_waits
    log = Log.new(writes: [[0x20, 0x21, 0], [0xb0, 0x32, 7], [0xb0, 0x12, 3]], ticks_per_second: 700)

    assert_equal 10, log.total_ticks
  end

  def test_the_imf_bytes_of_a_file_are_the_writes
    bytes = [0x20, 0x21, 0x00, 0x00, 0xb0, 0x32, 0x2c, 0x01].pack("C*")

    assert_equal [[0x20, 0x21, 0], [0xb0, 0x32, 300]], Log.from_imf(bytes, ticks_per_second: 700).writes
  end

  def test_a_write_that_is_not_a_register_value_wait_is_refused
    error = assert_raises(ArgumentError) { Log.new(writes: [[0x20, 256, 0]], ticks_per_second: 700) }
    assert_match(/register/, error.message)
    assert_raises(ArgumentError) { Log.new(writes: [[0x20, 1, 70_000]], ticks_per_second: 700) }
    assert_raises(ArgumentError) { Log.from_imf("abc", ticks_per_second: 700) }
  end

  def test_a_tick_rate_that_does_not_divide_the_chips_steps_is_refused
    error = assert_raises(ArgumentError) { Log.new(writes: [[0x20, 1, 1]], ticks_per_second: 0) }
    assert_match(/ticks_per_second/, error.message)
  end

  def test_an_effect_sets_its_instrument_once_then_one_pitch_a_tick
    log = Log.effect(instrument: INSTRUMENT, block: 4, pitches: [0x41, 0x44, 0], ticks_per_second: 140)

    assert_equal 0, log.takes_voice
    assert_equal 3, log.total_ticks
    assert_equal [0x20, 0x21, 0], log.writes.first
    assert_equal [0xe3, 0x00, 0], log.writes[9], "the carrier's waveform is the last of its five"
    assert_equal [0xc0, 0, 0], log.writes[10]
    assert_equal [[0xa0, 0x41, 0], [0xb0, 0x30, 1], [0xa0, 0x44, 0], [0xb0, 0x30, 1], [0xb0, 0x10, 1]], log.writes.drop(11)
  end

  def test_an_effect_that_ends_held_lets_go
    log = Log.effect(instrument: INSTRUMENT, block: 1, pitches: [0x41], ticks_per_second: 140)

    assert_equal [0xb0, 0x04, 0], log.writes.last
  end

  def test_a_block_that_is_not_an_octave_is_refused
    assert_raises(ArgumentError) { Log.effect(instrument: INSTRUMENT, block: 8, pitches: [1], ticks_per_second: 140) }
  end

  def test_the_recording_lasts_as_long_as_the_waits
    log = Log.new(writes: [[0xa0, 0x41, 0], [0xb0, 0x32, 700]], ticks_per_second: 700)

    assert_in_delta 22_050, log.render(rate: 22_050).bytesize, 2
  end

  def test_a_rate_that_does_not_divide_the_chips_steps_renders_as_long_as_its_waits
    [560, 280].each do |rate|
      log = Log.new(writes: [[0xa0, 0x41, 0], [0xb0, 0x32, rate]], ticks_per_second: rate)

      assert_in_delta 22_050, log.render(rate: 22_050).bytesize, 2, "#{rate} ticks a second"
    end
  end

  def test_an_imf_file_with_its_length_header_is_refused_with_a_word_about_it
    error = assert_raises(ArgumentError) { Log.from_imf("\x08\x00".b + ([0x20, 0x21, 0, 0].pack("C*")), ticks_per_second: 700) }
    assert_match(/length/, error.message)
  end

  def test_the_source_of_a_log_is_the_same_every_time
    build = lambda do
      VBlank.game("D", consoles: %i[gba]) do
        screen :bitmap
        chip_song(:t, chip: :adlib, writes: [[0xa0, 1, 0], [0xb0, 0x32, 7]], ticks_per_second: 700).play
        game_loop { wait_vblank }
      end.program(console: :gba)
    end

    assert_equal VBlank::IR::Dump.source(build.call), VBlank::IR::Dump.source(build.call)
  end
end
