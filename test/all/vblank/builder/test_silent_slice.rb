# frozen_string_literal: true

require "test_helper"

# The slice `silent`, VBlank's own: `game.slice(:silent)` (`vblank run game.rb --slice silent`)
# builds the game with every sound verb built as nothing, to work on its picture faster. These
# hold that the picture is the picture of the game with sound, that no sound is built or logged,
# that it joins the game's own slices, and that a block given to a verb that takes data is run
# only where sound is built.
class TestSilentSlice < Minitest::Test
  Score = VBlank::Audio::Score

  ALL_CONSOLES = %i[gba gbc snes genesis ps1 dos].freeze

  # A recording of one square period, a one-note tune and effect, and an AdLib log and effect.
  PCM = ([40] * 8 + [-40] * 8).freeze
  ADLIB_WRITES = [[0x20, 0x21, 0], [0xa0, 0x41, 0], [0xb0, 0x32, 20]].freeze
  ADLIB_INSTRUMENT = {
    modulator: { character: 0x21, level: 0x3f, attack: 0xf0, sustain: 0x0f, wave: 0 },
    carrier: { character: 0x21, level: 0x00, attack: 0xf0, sustain: 0x0f, wave: 0 }
  }.freeze

  # A box that walks across the screen while the game plays every kind of sound the verbs make.
  # Built with no features it has none of its sound lines, the answer key for the picture.
  def self.game(slices: {})
    VBlank.game("HUSH", consoles: ALL_CONSOLES, slices: slices, features: { sounds: [] }) do
      screen :bitmap
      if feature?(:sounds)
        enable_sound main_volume: 0.5
        define_sound :coin, frequency: 988
        song(:tune) do
          tempo 140
          note :C4, :quarter
        end
        note = VBlank::Audio::Score::Note.new(at: 0, key: :C5)
        effect = VBlank::Audio::Score.new(tempo: 150, parts: [VBlank::Audio::Score::Part.new(notes: [note])])
        music = songs :music, [effect]
        effects = sound_effects :sfx, { ping: effect }
        clip = sample :clip, pcm: PCM, rate: 8000
        horn = instrument :horn, pcm: PCM, rate: 8000
        chime = adlib_song :chime, writes: ADLIB_WRITES, ticks_per_second: 700
        ping = adlib_effect :ping, ticks_per_second: 140, block: 4, pitches: [0x41, 0x44, 0],
                                   instrument: ADLIB_INSTRUMENT
      end
      x = var :x, setting(:start, 0)
      pass = var :pass, 0
      game_loop do
        pass += 1
        x += 2
        if feature?(:sounds)
          play_song :tune if pass == 1
          music.play 0 if pass == 2
          effects.play :ping if pass == 3
          clip.play if pass == 4
          horn.play :C4 if pass == 5
          chime.play if pass == 6
          ping.play if pass == 7
          beep :coin if pass == 8
          noise :hit if pass == 9
          wave :triangle, :C4 if pass == 10
          stop_wave if pass == 11
          music_volume 50 if pass == 12
          hold_music if pass == 13
          release_music if pass == 14
          stop_music if pass == 15
          clip.stop if pass == 16
        end
        clear_screen :black
        fill_rect x, 20, 8, 8, :red
      end
    end
  end

  private def interpreted(game, frames: 20)
    pictures = []
    player = VBlank::IR::Backends::Reference.new
    player.each_vblank { pictures << player.screen.to_a }
    player.run(game.program(console: :gba), frames: frames)
    [player, pictures]
  end

  def test_a_silent_game_plays_the_picture_of_the_game_with_sound_frame_by_frame
    _, with_sound = interpreted(self.class.game)
    _, silent = interpreted(self.class.game.slice(:silent))

    refute_empty silent
    assert_equal with_sound, silent
  end

  def test_the_game_with_sound_logs_sound_and_the_silent_game_logs_none
    heard, = interpreted(self.class.game)
    silent, = interpreted(self.class.game.slice(:silent))

    refute_empty heard.audio, "the answer key must sound, or this proves nothing"
    assert_empty silent.audio
    assert_nil silent.music_playing
  end

  def test_a_silent_game_is_the_game_written_with_no_sound_lines
    _, written_silent = interpreted(self.class.game.with_features)
    _, silent = interpreted(self.class.game.slice(:silent))

    assert_equal written_silent, silent
  end

  def test_a_silent_program_holds_no_sound_node
    program = self.class.game.slice(:silent).program(console: :gba)

    assert_nil VBlank::IR::Dump.source(program)[/sound|song|sample|beep|music|wave|noise/i]
  end

  def test_every_console_builds_the_silent_game_and_plays_its_picture
    player = game_player.run(self.class.game.slice(:silent).program(console: game_console), frames: 6)

    assert_equal 12, player[:x]
    assert_empty player.audio
  end

  def test_silent_joins_the_slices_of_the_game
    game = self.class.game(slices: { early: { settings: { start: 3 } } })
    joined = game.slice(:silent, :early)

    assert_equal VBlank::IR::Dump.source(game.slice(:early).slice(:silent).program(console: :gba)),
                 VBlank::IR::Dump.source(joined.program(console: :gba))
    player, = interpreted(joined, frames: 3)
    assert_equal 9, player[:x], "the game's own slice still sets where the box starts"
    assert_empty player.audio
  end

  def test_silent_is_in_the_name_list_of_no_game_and_still_builds
    assert_empty self.class.game.slices
    refute_empty interpreted(self.class.game.slice(:silent), frames: 2).last
  end

  def test_a_game_that_does_not_name_silent_still_sounds
    player, = interpreted(self.class.game)

    refute_empty player.audio
  end

  def test_the_block_of_a_data_verb_is_not_run_in_a_silent_build
    runs = []
    interpreted_builder = lambda do |left_out|
      b = Builder.new(options: VBlank::Cartridge::Options.new(left_out: left_out))
      b.instance_eval do
        enable_sound
        sample(:door, rate: 8000) { runs << :sample && PCM }
        instrument(:horn, rate: 8000) { runs << :instrument && PCM }
        adlib_song(:tune, ticks_per_second: 700) { runs << :adlib_song && ADLIB_WRITES }
        adlib_effect(:ping, ticks_per_second: 140, block: 4, instrument: ADLIB_INSTRUMENT) { runs << :adlib_effect && [0x41, 0] }
        songs(:music) { runs << :songs && [Score.new(tempo: 150, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C5)])])] }
        sound_effects(:sfx) { runs << :sound_effects && { hit: Score.new(tempo: 150, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C5)])]) } }
        game_loop {}
      end
      b.finalize_program
      b.program
    end

    interpreted_builder.call([:sound])
    assert_empty runs

    interpreted_builder.call([])
    assert_equal %i[sample instrument adlib_song adlib_effect songs sound_effects], runs
  end

  def test_a_data_verb_given_data_and_a_block_is_refused
    error = assert_raises(ArgumentError) do
      Builder.new.instance_eval { sample(:door, pcm: PCM, rate: 8000) { PCM } }
    end
    assert_match(/block/, error.message)
  end

  def test_every_sound_verb_has_its_silent_answer
    sound_verbs = [VBlank::Builder::Sound, VBlank::Builder::Music, VBlank::Builder::SampledAudio]
                  .flat_map(&:public_instance_methods)

    assert_empty sound_verbs - VBlank::Builder::SilentSound.public_instance_methods,
                 "a sound verb with no silent answer would build sound in a silent build"
  end
end
