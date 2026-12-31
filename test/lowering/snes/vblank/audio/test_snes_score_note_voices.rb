# frozen_string_literal: true

require "test_helper"
require "all/vblank/audio/test_score_note_voices"

# A note's own rattle and its own waveform, in a game on a sound driver's timer, where the sound
# unit's program plays the song. The checked run holds what it logs and writes to the
# interpreter's on every frame; each test then reads the two voices' registers. What every run
# plays is test/all/vblank/audio/test_score_note_voices.rb's.
class TestSNESScoreNoteVoices < Minitest::Test
  include ScoreNoteVoicesGames

  SNES = VBlank::IR::Backends::SNES
  Samples = SNES::Samples
  RATE = Rational(8000, 133) # the driver's wakes, about one a frame

  WAVE_SOURCE = 0x24 # SRCN of the third voice, the wave voice
  NOISE_SOURCE = 0x34 # ...and of the fourth, the noise voice
  NOISE_ON = 0x3D

  # A pass inside each of the song's four notes, and the same four a time round later.
  IN_EACH_NOTE = [4, 12, 20, 28, 44, 52, 60, 68].freeze

  private def timer_song_program(song)
    VBlank.game("VOICES", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE
      music = songs :music, [song]
      game_loop do
        music.play 0
        wait_vblank
      end
    end.program(console: :snes)
  end

  private def timer_effect_program(song)
    VBlank.game("VOICES", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE
      effects = sound_effects :sfx, { hit: song }
      pass = 0
      game_loop do
        pass += 1
        effects.play :hit if pass == 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  # A game that sets its music volume, on a driver's timer unless +timer+ is false, whose sound
  # effect is +song+.
  private def effect_at_a_music_volume(song, timer: true)
    VBlank.game("VOICES", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE if timer
      effects = sound_effects :sfx, { hit: song }
      pass = 0
      game_loop do
        pass += 1
        music_volume 25 if pass == 1
        effects.play :hit if pass == 2
        music_volume 100 if pass == 20
        wait_vblank
      end
    end.program(console: :snes)
  end

  private def run_of(program, frames:) = SNES::CheckedRun.new.run(program, frames: frames)

  private def rattles_logged(run) = run.audio.select { |kind, hit| kind == :noise && hit }.map { |_, hit| hit[:metallic] }

  private def shapes_logged(run) = run.audio.filter_map { |kind, wave| wave[:shape] if kind == :wave && wave }

  # Whether the noise voice plays the rattle's recording rather than the sound unit's noise.
  private def rattling?(dsp)
    dsp.getbyte(NOISE_SOURCE) == Samples::METALLIC && dsp.getbyte(NOISE_ON).nobits?(1 << SNES::DSPWrites::NOISE_VOICE)
  end

  def test_each_drum_hit_and_wave_note_sounds_as_it_says
    program = timer_song_program(rattle_and_wave_song)
    log = run_of(program, frames: 70)

    assert_equal [true, false, true, false, true, false, true, false], rattles_logged(log).first(8)
    assert_equal [:sine, STEPPED, PART_WAVE, :sine] * 2, shapes_logged(log).first(8)

    registers = IN_EACH_NOTE.map { |frames| run_of(program, frames: frames).dsp_registers }
    assert_equal [true, false, true, false] * 2, registers.map { |dsp| rattling?(dsp) }

    sources = registers.map { |dsp| dsp.getbyte(WAVE_SOURCE) }
    sine, stepped, part_wave, = sources
    assert_equal 3, [sine, stepped, part_wave].uniq.size, "a recording to each waveform"
    assert_equal [sine, stepped, part_wave, sine] * 2, sources
  end

  # Without a sound driver's timer the console's own player plays these notes, as it did before the
  # sound unit's program could.
  def test_a_game_that_names_no_timer_keeps_the_consoles_player
    program = rattle_and_wave_builder(options: VBlank::Cartridge::Options.new(console: :snes)).program

    refute SNES::Lowering::Sound.sound_program?(program)
  end

  def test_a_sound_effects_notes_rattle_and_change_wave_as_they_say
    program = timer_effect_program(rattle_and_wave_song)
    log = run_of(program, frames: 45)

    assert_equal [true, false, true, false], rattles_logged(log)
    assert_equal [:sine, STEPPED, PART_WAVE, :sine], shapes_logged(log)

    registers = IN_EACH_NOTE.first(4).map { |frames| run_of(program, frames: frames).dsp_registers }
    assert_equal [true, false, true, false], registers.map { |dsp| rattling?(dsp) }
    sources = registers.map { |dsp| dsp.getbyte(WAVE_SOURCE) }
    assert_equal 3, sources.uniq.size
    assert_equal sources[0], sources[3]
  end

  # A sound effect does not follow the music volume, so its notes' own rattles and waveforms are
  # its rows' as they are without one. A song's are refused (test_snes_sound_program_refused.rb).
  def test_a_sound_effects_notes_rattle_and_change_wave_under_a_music_volume
    program = effect_at_a_music_volume(rattle_and_wave_song)
    assert SNES::Lowering::Sound.sound_program?(program)
    log = run_of(program, frames: 45)

    assert_equal [true, false, true, false], rattles_logged(log)
    assert_equal [:sine, STEPPED, PART_WAVE, :sine], shapes_logged(log)
    registers = IN_EACH_NOTE.first(4).map { |frames| run_of(program, frames: frames + 1).dsp_registers }
    assert_equal [true, false, true, false], registers.map { |dsp| rattling?(dsp) }
    assert_equal 3, registers.map { |dsp| dsp.getbyte(WAVE_SOURCE) }.uniq.size
  end

  # Without a sound driver's timer the console's own player has this game, and refuses it as it did
  # before the sound unit's program could play it.
  def test_an_effects_own_rattle_under_a_music_volume_with_no_timer_is_refused_as_before
    program = effect_at_a_music_volume(rattle_and_wave_song, timer: false)

    error = assert_raises(SNES::Lowering::NotMadeYet) { SNES.new.build(program) }
    assert_match(/`wave:` or `metallic:`/, error.message)
  end

  # A note that names a waveform and a volume of its own: the program logs a waveform's recording,
  # which holds the loudness, so the log tells the note's volume only from the note's own
  # waveform. A drum hit's volume register holds less for a hiss than for a rattle at one volume,
  # so its volume is told from the note's own rattle.
  def test_a_note_names_its_volume_with_its_waveform_or_its_rattle
    drums = [[true, 9], [false, 9], [true, 4], [false, 15]].each_with_index.map do |(rattles, volume), at|
      Note.new(at: at * 8, length: LENGTH, key: 60, metallic: rattles, volume: volume)
    end
    pad = [[:sine, 15], [:sine, 8], [:triangle, 8], [nil, 8]].each_with_index.map do |(wave, volume), at|
      Note.new(at: at * 8, length: LENGTH, key: 57, wave: wave, volume: volume)
    end
    song = Score.new(tempo: 150, length: 40,
                     parts: [Part.new(plays: :noise, notes: drums), Part.new(plays: PART_WAVE, notes: pad)])
    log = run_of(timer_song_program(song), frames: 38)

    volumes = log.audio.filter_map { |entry| [entry[1], entry[4]] if entry.first == :voice && entry[3].positive? }
    assert_equal [9, 9, 4, 15], volumes.select { |channel, _| channel == 4 }.map(&:last).first(4)
    assert_equal [15, 8, 8, 8], volumes.select { |channel, _| channel == 3 }.map(&:last).first(4)
  end
end
