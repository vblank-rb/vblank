# frozen_string_literal: true

require "test_helper"

# A wave or noise note's own volume in a game that sets the music volume, on a sound driver's
# timer, where the sound unit's program plays the song. The checked run holds what it logs and
# writes to the interpreter's on every frame.
class TestSNESNoteVolumes < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Samples = SNES::Samples
  RATE = Rational(8000, 133) # the driver's wakes, about one a frame

  WAVE_SOURCE = 0x24  # SRCN of the third voice, the wave voice
  NOISE_VOLUME = 0x30 # VOL (L) of the fourth, the noise voice

  # An eighth is twelve frames. +:tune+ begins with a note that names its volume, so a switch to
  # it starts at that volume, and has notes at their part's volume after ones that name one, a
  # rest, and a note at the same volume as the one before. +:other+ begins at its parts' volumes.
  private def switching_program(level: 50)
    VBlank.game("VOLUMES", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE
      song :tune do
        tempo 150
        voice(:hum, plays: :sine) do
          volume 15
          note :C4, :eighth, volume: 4
          note :E4, :eighth
          rest :eighth
          note :G4, :eighth, volume: 9
          note :A4, :eighth, volume: 9
        end
        voice(:drum, plays: :noise) do
          volume 12
          note :C6, :eighth, volume: 5
          note :C6, :eighth
          rest :eighth
          note :C6, :eighth, volume: 9
          note :C6, :eighth, volume: 9
        end
      end
      song :other do
        tempo 150
        voice(:hum, plays: :sine) do
          note :D4, :eighth
          note :F4, :eighth, volume: 7
        end
        voice(:drum, plays: :noise) do
          note :C5, :eighth
          note :C5, :eighth, volume: 3
        end
      end
      pass = 0
      game_loop do
        pass += 1
        music_volume level if pass == 1
        play_song :tune if pass == 2
        music_volume 100 if pass == 20
        play_song :other if pass == 80
        play_song :tune if pass == 110
      end
    end.program(console: :snes)
  end

  private def run_of(program, frames:) = SNES::CheckedRun.new.run(program, frames: frames)

  # The volume each [:voice ...] entry of +channel+ names, rests left out.
  private def volumes_logged(run, channel)
    run.audio.filter_map { |entry| entry[4] if entry.first == :voice && entry[1] == channel && entry[3].positive? }
  end

  # The noise voice's volume register for a hit at +volume+ where the game's music volume is
  # +level+.
  private def hit_register(volume, level)
    heard = VBlank::IR::Tunes.scaled_volume(volume, level * VBlank::IR::Tunes::FULL_LEVEL / 100)
    (heard * SNES::DSPWrites::VOLUME_STEP * SNES::DSPWrites::HISS_SCALE).round
  end

  def test_a_note_plays_at_its_own_volume_under_the_music_volume
    program = switching_program
    log = run_of(program, frames: 135)

    assert_equal [4, 15, 9, 9, 4, 15], volumes_logged(log, 3).first(6)
    assert_equal [5, 12, 9, 9, 5, 12], volumes_logged(log, 4).first(6)

    hit = run_of(program, frames: 8).dsp_registers
    assert_equal hit_register(5, 50), hit.getbyte(NOISE_VOLUME), "the first hit, at half"
    louder = run_of(program, frames: 45).dsp_registers
    assert_equal hit_register(9, 100), louder.getbyte(NOISE_VOLUME), "a later hit, at full"
    quiet = run_of(program, frames: 30).dsp_registers
    refute_equal quiet.getbyte(WAVE_SOURCE), louder.getbyte(WAVE_SOURCE), "the wave voice's recording to its loudness"
  end

  # A sound effect's notes play at their own volume, whatever the music volume.
  def test_a_sound_effects_note_keeps_its_own_volume_under_the_music_volume
    hit = VBlank::Audio::Score.new(tempo: 150, length: 24, parts: [
      VBlank::Audio::Score::Part.new(plays: :noise, volume: 12, notes: [
        VBlank::Audio::Score::Note.new(at: 0, length: 10, key: 60, volume: 5),
        VBlank::Audio::Score::Note.new(at: 12, length: 10, key: 60)
      ]),
      VBlank::Audio::Score::Part.new(plays: :sine, volume: 15, notes: [
        VBlank::Audio::Score::Note.new(at: 0, length: 10, key: 57, volume: 4),
        VBlank::Audio::Score::Note.new(at: 12, length: 10, key: 57)
      ])
    ])
    program = VBlank.game("VOLUMES", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE
      effects = sound_effects :sfx, { hit: hit }
      pass = 0
      game_loop do
        pass += 1
        music_volume 25 if pass == 1
        effects.play :hit if pass == 2
      end
    end.program(console: :snes)
    log = run_of(program, frames: 30)

    assert_equal [5, 12], volumes_logged(log, 4)
    assert_equal [4, 15], volumes_logged(log, 3)
  end

  # A drum hit at a volume of nought holds no voice and sounds nothing, at any music volume.
  def test_a_note_at_nought_under_the_music_volume
    program = VBlank.game("VOLUMES", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE
      song :tune do
        tempo 150
        voice(:hum, plays: :sine) { note :C4, :eighth; note :E4, :eighth }
        voice(:drum, plays: :noise) { note :C6, :eighth; note :C6, :eighth, volume: 0 }
      end
      pass = 0
      game_loop do
        pass += 1
        music_volume 50 if pass == 1
        play_song :tune if pass == 2
      end
    end.program(console: :snes)
    log = run_of(program, frames: 60)

    assert_equal [12, 0, 12, 0], volumes_logged(log, 4).first(4)
  end

  # A wave part at a volume of 1 or 0, with notes louder than it, and an effect's wave part at
  # nought: the wave voice has no recording so quiet, so such a note is logged and holds no voice.
  private def quiet_wave_game(timer: true)
    score = VBlank::Audio::Score
    hush = score.new(tempo: 150, length: 12, plays_once: true,
                     parts: [score::Part.new(plays: :sine, volume: 0, notes: [score::Note.new(at: 0, length: 6, key: 64)])])
    VBlank.game("QUIET", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE if timer
      song :tune do
        tempo 150
        voice :hum, plays: :sine do
          volume 1
          note :C4, :eighth, volume: 12
          note :E4, :eighth
          note :G4, :eighth, volume: 0
          note :A4, :eighth, volume: 9
        end
      end
      song :still do
        tempo 150
        voice :hum, plays: :sine do
          volume 0
          note :C4, :eighth
          note :E4, :eighth
        end
      end
      effects = sound_effects :sfx, { hush: hush }
      pass = 0
      game_loop do
        pass += 1
        play_song :tune if pass == 1
        music_volume 50 if pass == 4
        music_volume 100 if pass == 16
        effects.play :hush if pass == 40
        music_volume 25 if pass == 42
        play_song :still if pass == 60
        music_volume 75 if pass == 70
        play_song :tune if pass == 80
      end
    end.program(console: :snes)
  end

  def test_a_wave_note_too_quiet_to_play_under_the_music_volume_holds_no_voice
    program = quiet_wave_game
    log = run_of(program, frames: 110)

    assert SNES::Lowering::Sound.sound_program?(program)
    assert_equal [12, 1, 0, 9], volumes_logged(log, 3).first(4)
  end

  # Without a sound driver's timer the console's own player plays these, as it did before the sound
  # unit's program could.
  def test_a_quiet_wave_part_in_a_game_that_names_no_timer_keeps_the_consoles_player
    refute SNES::Lowering::Sound.sound_program?(quiet_wave_game(timer: false))
  end
end
