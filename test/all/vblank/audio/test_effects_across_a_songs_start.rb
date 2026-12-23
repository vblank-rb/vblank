# frozen_string_literal: true

require "test_helper"

# A sound effect sounding while the game changes its songs, on a sound driver's timer. A song's
# start can change what the effects count: its tempo, under `effects_tempo: :song`, and the count
# itself, where the driver sets it (`tick_count_at_song_start:`). Every run plays each game and is
# held to the interpreter, which is the answer key.
#
# The effect has eight notes, one each two ticks, at 40 ticks a second. Song 0 is four ticks at 10 a
# second and plays once. Song 1 ticks 76 times a second.
class TestEffectsAcrossASongsStart < Minitest::Test
  Score = VBlank::Audio::Score

  WAKES = Rational(250, 3)
  KEYS = %i[C4 E4 G4 A4 B4 C5 E4 G4].freeze

  private def note(key, at) = Score::Note.new(at: at, key: key, length: 1)

  private def chime
    notes = KEYS.each_with_index.map { |key, at| note(key, at * 2) }
    Score.new(tempo: 100, ticks_per_beat: 24, length: notes.size * 2, plays_once: true,
              parts: [Score::Part.new(notes: notes)])
  end

  private def noise(tempo, length, plays_once: false)
    Score.new(tempo: tempo, ticks_per_beat: 24, length: length, plays_once: plays_once,
              parts: [Score::Part.new(plays: :noise, notes: [note(:C3, 0)])])
  end

  # +acts+ is what the game asks on which pass: `[pass, [:play, n]]`, `[pass, :stop]` or
  # `[pass, :chime]`.
  private def game(acts, **driver)
    effect = chime
    tunes = [noise(25, 4, plays_once: true), noise(190, 96)]
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: VBlank::Testing.console))
    b.instance_eval do
      screen :bitmap
      enable_sound
      sound_driver(interrupts_per_second: WAKES, **driver)
      effects = sound_effects :sfx, { chime: effect }
      music = songs :music, tunes
      count = var(:count, 0)
      game_loop do
        acts.each do |pass, act|
          case act
          in :chime then effects.play :chime if count == pass
          in :stop then stop_music if count == pass
          in [:play, song] then music.play song if count == pass
          end
        end
        count = count + 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # The effect's notes that sound in +frames+ of the game.
  private def chime_notes(acts, frames: 90, **driver)
    audio = game_player.run(game(acts, **driver), frames: frames).audio
    audio.count { |entry| entry[0] == :note && entry[1] == :"sfx.chime" && entry[2].positive? }
  end

  START_COUNTS = [nil, 0, 1 / 4r, 255 / 256r].freeze

  %i[song own].each do |tempo|
    define_method(:"test_an_effect_after_a_song_that_played_once_ticks_on_its_count_#{tempo}") do
      (START_COUNTS - [nil]).each do |start|
        acts = [[3, [:play, 0]], [40, :chime]]

        assert_operator chime_notes(acts, effects_tempo: tempo, tick_count_at_song_start: start), :>, 0, start
      end
    end

    define_method(:"test_an_effect_sounding_as_a_song_starts_#{tempo}") do
      START_COUNTS.each do |start|
        driver = { effects_tempo: tempo, tick_count_at_song_start: start }
        [
          [[3, :chime], [8, [:play, 1]]],
          [[3, [:play, 0]], [10, :chime], [13, [:play, 1]]],
          [[3, [:play, 1]], [6, :stop], [10, :chime], [13, [:play, 1]]]
        ].each { |acts| assert_operator chime_notes(acts, **driver), :>, 0, "#{start} #{acts}" }
      end
    end
  end
end
