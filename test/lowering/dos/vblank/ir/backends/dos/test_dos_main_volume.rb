# frozen_string_literal: true

require "test_helper"

# The main volume of all the sound (`enable_sound main_volume:`) on the AdLib. The card has no volume for the whole
# chip, so the build plays every voice's carrier lower by that much (OPL2.level_for): songs, sound effects and the
# beep's channel alike. DOS::CheckedRun holds the card's writes to the interpreter's log, whose
# [:enabled, n] entry the writes follow; the listening tests read the loudest sample of each frame the card made
# (HeadlessRun#loudest_each_frame), so a mistake the log and the writes share is heard.
class TestDOSMainVolume < Minitest::Test
  DOS = VBlank::IR::Backends::DOS
  OPL2 = VBlank::Audio::OPL2
  Score = VBlank::Audio::Score

  private def program_of(&game) = VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos)

  private def played(program, frames)
    run = DOS::CheckedRun.new
    run.run(program, frames: frames)
    run
  end

  private def loudness(run, frames) = run.loudest_each_frame[frames].max

  # Public because a game block calls it back (test = self).
  def sound_tune(builder)
    builder.song :tune do
      tempo 120
      voice(:lead) { |v| 8.times { v.note :C4, :whole } }
    end
  end

  private def song_at(main_volume, music_percent: nil)
    test = self
    program_of do
      screen :bitmap
      main_volume ? enable_sound(main_volume: main_volume) : enable_sound
      test.sound_tune(self)
      game_loop do
        music_volume music_percent if music_percent
        play_song :tune
      end
    end
  end

  private def beep_at(main_volume)
    program_of do
      screen :bitmap
      main_volume ? enable_sound(main_volume: main_volume) : enable_sound
      define_sound :hum, frequency: 440, decay: :none, volume: 15
      pass = var :pass, 0
      game_loop do
        pass += 1
        beep :hum if pass == 1
      end
    end
  end

  private def effect_at(main_volume)
    effect = Score.new(parts: [Score::Part.new(plays: nil, notes: [Score::Note.new(at: 0, key: 84, length: 40)])],
                       tempo: 150, ticks_per_beat: 4, priority: 1)
    program_of do
      screen :bitmap
      main_volume ? enable_sound(main_volume: main_volume) : enable_sound
      sfx = sound_effects :sfx, [effect]
      pass = var :pass, 0
      game_loop do
        pass += 1
        sfx.play 0 if pass == 1
      end
    end
  end

  LEVELS = [127, 96, 64, 32, 8].freeze

  def test_a_song_is_quieter_at_each_lower_main_volume
    heard = LEVELS.map { |volume| loudness(played(song_at(volume), 40), 20..38) }

    assert_equal heard.sort.reverse, heard
    assert_equal heard.uniq, heard
    assert_operator heard.first, :>, 1000
  end

  def test_a_beep_is_quieter_at_each_lower_main_volume
    heard = LEVELS.map { |volume| loudness(played(beep_at(volume), 40), 10..38) }

    assert_equal heard.sort.reverse, heard
    assert_equal heard.uniq, heard
    assert_operator heard.first, :>, 1000
  end

  def test_a_sound_effect_is_quieter_at_each_lower_main_volume
    heard = LEVELS.map { |volume| loudness(played(effect_at(volume), 40), 10..38) }

    assert_equal heard.sort.reverse, heard
    assert_equal heard.uniq, heard
  end

  def test_the_loudest_main_volume_plays_as_a_game_that_names_none
    assert_equal loudness(played(song_at(nil), 40), 20..38), loudness(played(song_at(127), 40), 20..38)
    assert_equal loudness(played(beep_at(nil), 40), 10..38), loudness(played(beep_at(127), 40), 10..38)
  end

  # The chip's lowest level is still about 47 decibels down, so a main volume of nothing keeps every key up.
  def test_a_main_volume_of_nothing_is_silent
    assert_equal 0, loudness(played(song_at(0), 40), 20..38)
    assert_equal 0, loudness(played(beep_at(0), 40), 10..38)
    assert_equal 0, loudness(played(effect_at(0), 40), 10..38)
  end

  def test_every_accepted_main_volume_plays_as_the_interpreter_logs_it
    [0, 1, 2, 5, 31, 63, 64, 100, 126, 127, 0.25, 0.5, 1.0].each do |volume|
      played(song_at(volume), 12)
      played(beep_at(volume), 12)
      played(effect_at(volume), 12)
    end
  end

  def test_the_main_volume_lowers_the_music_volume_further
    full = loudness(played(song_at(nil, music_percent: 50), 40), 20..38)
    both = loudness(played(song_at(64, music_percent: 50), 40), 20..38)
    main_only = loudness(played(song_at(64), 40), 20..38)

    assert_operator both, :<, full
    assert_operator both, :<, main_only
    # Music volume 50% is 6 decibels down and a main volume of 64 is 6 more: a quarter of the sound's strength, within a step.
    assert_in_delta 0.25, both.to_f / loudness(played(song_at(nil), 40), 20..38), 0.04
  end

  # Pinned from the decibels, not from OPL2.level_for: 64 of 127 is 5.9 dB down, which is 8 steps of 0.75 dB.
  def test_the_attenuation_of_each_main_volume_is_in_decibels
    assert_equal 0, OPL2.main_attenuation(127)
    assert_equal 8, OPL2.main_attenuation(64)
    assert_equal 3, OPL2.main_attenuation(96)
    assert_equal 16, OPL2.main_attenuation(32)
    assert_equal 56, OPL2.main_attenuation(1)
  end

  def test_a_main_volume_of_64_is_about_half_as_loud_as_127
    full = loudness(played(song_at(127), 40), 20..38)
    half = loudness(played(song_at(64), 40), 20..38)

    assert_in_delta 0.5, half.to_f / full, 0.06
  end

  def test_a_beep_that_fades_is_lowered_at_each_step
    program = program_of do
      screen :bitmap
      enable_sound main_volume: 48
      define_sound :ping, frequency: 440, decay: :medium, volume: 15
      pass = var :pass, 0
      game_loop do
        pass += 1
        beep :ping if pass == 1
      end
    end
    heard = played(program, 60).loudest_each_frame

    assert_operator heard[8, 4].max, :>, heard[50, 4].max
  end

  def test_the_level_the_card_is_given_is_the_volume_lowered_by_the_main_volume
    run = played(beep_at(64), 10)
    level = run.opl_writes.select { |_, register, _| register == 0x43 }.map(&:last).last

    assert_equal OPL2.level_for(15, main_volume: 64), level
    assert_operator level, :>, OPL2.level_for(15)
  end

  def test_a_game_with_no_main_volume_writes_what_it_always_did
    assert_equal OPL2.level_for(9), OPL2.level_for(9, main_volume: nil)
  end
end
