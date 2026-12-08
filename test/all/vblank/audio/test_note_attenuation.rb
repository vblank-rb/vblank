# frozen_string_literal: true

require "test_helper"

# A note that names the chip's own attenuation (`attenuation:` on a Score::Note), 0 (loudest) to 15 (silent), where a
# `volume:` has 16 linear levels that skip some of the chip's. A console whose volume is linear plays the nearest
# volume, and the interpreter's log says so: the voice's volume is that, and its fall (Audio::NoteFall) holds the
# attenuation named. The Genesis writes it exactly: test/lowering/genesis/vblank/ir/backends/genesis/test_genesis_song_attenuation.rb.
class TestNoteAttenuation < Minitest::Test
  Score = VBlank::Audio::Score
  NoteFall = VBlank::Audio::NoteFall

  TEMPO = 3240

  private def score(*notes, plays: nil)
    Score.new(tempo: TEMPO, ticks_per_beat: 1, length: 20, plays_once: true,
              parts: [Score::Part.new(notes: notes, plays: plays)])
  end

  private def note(**said) = Score::Note.new(at: 0, key: :A4, **said)

  private def game_of(song)
    b = VBlank::Builder.new
    b.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, [song]
      game_loop do
        music.play 0
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  private def voices_of(song) = Reference.new.run(game_of(song), frames: 6).audio.select { |entry| entry.first == :voice && entry[3].positive? }

  def test_a_note_logs_the_nearest_linear_volume_and_the_attenuation_it_named
    voice = voices_of(score(note(attenuation: 8))).first

    assert_equal 2, voice[4]
    assert_equal NoteFall.attenuating(8), voice[10]
  end

  def test_an_attenuation_falls_from_where_it_starts
    voice = voices_of(score(note(attenuation: 5, fall: { steps: 2, every: 1 }))).first

    assert_equal 5, voice[4]
    assert_equal NoteFall.new(steps: 2, after: 284, every: 284, attenuation: 5), voice[10]
  end

  def test_a_note_that_names_none_logs_none
    assert_nil voices_of(score(note(volume: 9))).first[10]
  end

  def test_each_attenuation_is_a_volume_no_louder_than_the_one_below_it
    volumes = (0..15).map { |attenuation| NoteFall::NEAREST_VOLUME.fetch(attenuation) }

    assert_equal volumes.sort.reverse, volumes
    assert_equal 15, volumes.first
    assert_equal 0, volumes.last
  end

  def test_a_drum_hit_can_name_one
    voice = voices_of(score(note(key: :C4, attenuation: 4), plays: :noise)).first

    assert_equal 4, voice[10].attenuation
  end

  def test_an_attenuation_past_the_chips_is_refused
    error = assert_raises(ArgumentError) { score(note(attenuation: 16)).to_song }
    assert_match(/attenuation/, error.message)
    assert_raises(ArgumentError) { score(note(attenuation: -1)).to_song }
    assert_raises(ArgumentError) { score(note(attenuation: 2.5)).to_song }
  end

  def test_a_note_that_names_a_volume_and_an_attenuation_is_refused
    error = assert_raises(ArgumentError) { score(note(attenuation: 4, volume: 9)).to_song }
    assert_match(/volume/, error.message)
  end

  def test_a_note_on_the_wave_voice_cannot_name_one
    error = assert_raises(ArgumentError) { score(note(attenuation: 4), plays: :sawtooth).to_song }
    assert_match(/attenuation/, error.message)
  end

  def test_a_game_for_another_console_plays_it_as_the_nearest_volume
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
    song = score(note(attenuation: 8))
    builder.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, [song]
      game_loop { music.play 0 }
    end
    builder.finalize_program

    assert_equal 2, Reference.new.run(builder.program, frames: 4).audio.find { |entry| entry.first == :voice && entry[3].positive? }[4]
  end
end
