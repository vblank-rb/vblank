# frozen_string_literal: true

require "test_helper"

# A sound driver whose sound effects take a voice from the song for good (`sound_driver
# effects_take_voices_from_song: true`), as Compile's driver for the Mean Bean Machine does: once an
# effect has sounded on a voice, the song is silent there after the effect ends, though its other parts
# and its timing go on, until a song starts again. Without the setting the song is heard on the voice
# again from its next note.
#
# The interpreter is the answer key and the Genesis cartridge is checked against it after every pass
# (game_player), so the cartridge has to leave the same notes out.
class TestEffectsTakeVoicesOnTheGenesis < Minitest::Test
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  # Square notes one every ten frames: C4 E4 G4 C5 E5, on the first square voice.
  LEAD = %i[C4 E4 G4 C5 E5].freeze
  LEAD_PITCHES = [262, 330, 392, 523, 659].freeze
  # A second part on the other square voice, one note every ten frames too.
  BASS_PITCHES = [131, 165, 196, 262, 330].freeze
  EFFECT_AT = 15
  SECOND_SONG_AT = 35
  # Before the song comes round.
  FRAMES = 48
  FRAMES_WITH_SECOND_SONG = 70

  private def song
    Score.new(tempo: 150, length: 50, parts: [
                Part.new(notes: LEAD.each_with_index.map { |key, n| Note.new(at: n * 10, key: key, length: 10) }),
                Part.new(notes: %i[C3 E3 G3 C4 E4].each_with_index.map { |key, n| Note.new(at: n * 10, key: key, length: 10) })
              ])
  end

  # A blip of 6 frames on the first square voice, over before the song's next note.
  private def blip = Score.new(tempo: 150, length: 6, plays_once: true, parts: [Part.new(notes: [Note.new(at: 0, key: :A5, length: 6)])])

  # What the first two voices sounded, as [channel, who, pitch], when the game asks for the blip at EFFECT_AT and,
  # with +second_song+, for a song again at SECOND_SONG_AT.
  private def played(takes:, second_song: false)
    tunes = [song, song]
    effects = { blip: blip }
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    b.instance_eval do
      sound_driver effects_take_voices_from_song: true if takes
      screen :bitmap
      clear_screen :black
      enable_sound
      music = songs :music, tunes
      list = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        count.write_value count + 1
        music.play 0 if count == 1
        list.play :blip if count == EFFECT_AT
        music.play 1 if second_song && count == SECOND_SONG_AT
        wait_vblank
      end
    end
    b.finalize_program
    player = game_player
    seen = []
    logged = 0
    player.each_vblank do |frame|
      player.audio.drop(logged).each { |entry| seen << [entry[1], entry[2], entry[3]] if entry.first == :voice && entry[1] <= 2 }
      logged = player.audio.size
    end
    player.run(b.program, frames: second_song ? FRAMES_WITH_SECOND_SONG : FRAMES)
    seen
  end

  private def pitches_on(channel, seen, among) = seen.select { |on, _, pitch| on == channel && among.include?(pitch) }.map(&:last)

  private def lead_pitches(seen) = pitches_on(1, seen, LEAD_PITCHES)

  def test_the_song_is_heard_on_the_voice_again_after_the_effect_by_default
    assert_equal [262, 330, 392, 523, 659], lead_pitches(played(takes: false))
  end

  def test_the_song_stays_silent_on_the_voice_an_effect_sounded_on
    seen = played(takes: true)

    assert_equal [262, 330], lead_pitches(seen), "the notes before the effect, then none"
    assert seen.any? { |_, who, pitch| who == :"sfx.blip" && pitch.positive? }, "the effect itself sounded"
  end

  def test_the_song_goes_on_in_time_and_on_its_other_part
    seen = played(takes: true)

    assert_equal BASS_PITCHES, pitches_on(2, seen, BASS_PITCHES)
  end

  def test_a_song_started_again_gives_the_voice_back
    pitches = lead_pitches(played(takes: true, second_song: true))

    assert_equal [262, 330, 262, 330, 392, 523], pitches
  end
end
