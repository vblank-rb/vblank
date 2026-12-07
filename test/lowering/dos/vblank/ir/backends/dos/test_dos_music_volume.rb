# frozen_string_literal: true

require "test_helper"

# The music volume and the music fades on the AdLib (DOS::Runtime::Music with a level). The volume reaches each
# voice's carrier as its total level, so the chip itself plays the note quieter. DOS::CheckedRun holds the
# card's writes to the interpreter's sound log, but a mistake both could share is only found by listening:
# these tests read the loudest sample of each frame the card made (HeadlessRun#loudest_each_frame).
class TestDOSMusicVolume < Minitest::Test
  DOS = VBlank::IR::Backends::DOS
  Score = VBlank::Audio::Score

  private def program_of(&game) = VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos)

  private def played(program, frames)
    run = DOS::CheckedRun.new
    run.run(program, frames: frames)
    run
  end

  # A tune of long held notes on one square voice, which sounds all through a short run.
  # Public because a game block calls it back (test = self).
  def sound_tune(builder)
    builder.song :tune do
      tempo 120
      voice(:lead) { |v| 8.times { v.note :C4, :whole } }
    end
  end

  # Plays the tune from pass 1 and sets the music volume to +percent+ on pass +set_on+.
  private def tune_at_volume(percent, set_on: 1)
    test = self
    program_of do
      screen :bitmap
      enable_sound
      test.sound_tune(self)
      pass = var :pass, 0
      game_loop do
        pass += 1
        music_volume percent if pass == set_on
        play_song :tune
      end
    end
  end

  private def loudness(run, frames) = run.loudest_each_frame[frames].max

  def test_each_music_volume_is_quieter_than_the_one_above_it
    levels = [100, 75, 50, 25].map { |percent| loudness(played(tune_at_volume(percent), 40), 20..38) }

    assert_equal levels.sort.reverse, levels
    assert_equal levels.uniq, levels
    assert_operator levels.first, :>, 1000
  end

  def test_a_music_volume_of_nought_is_silent_and_one_of_a_hundred_is_as_written
    assert_operator loudness(played(tune_at_volume(0), 40), 20..38), :<, 100
    unset = program_of do
      screen :bitmap
      enable_sound
      song(:tune) { tempo 120 and voice(:lead) { |v| 8.times { v.note :C4, :whole } } }
      game_loop { play_song :tune }
    end
    assert_in_delta loudness(played(unset, 40), 20..38), loudness(played(tune_at_volume(100), 40), 20..38), 1
  end

  def test_every_kind_of_volume_a_game_can_say_plays_as_the_interpreter_does
    [0, 1, 6, 7, 33, 99, 100, 250, -5].each { |percent| played(tune_at_volume(percent), 20) }
  end

  def test_a_volume_set_while_a_note_sounds_changes_the_note_at_once
    program = tune_at_volume(25, set_on: 10)
    loud = played(program, 30).loudest_each_frame

    assert_operator loud[5, 4].min, :>, 1000
    assert_operator loud[20, 8].max, :<, loud[5] / 2
  end

  def test_a_volume_set_again_brings_the_note_back
    test = self
    program = program_of do
      screen :bitmap
      enable_sound
      test.sound_tune(self)
      pass = var :pass, 0
      game_loop do
        pass += 1
        music_volume 0 if pass == 8
        music_volume 100 if pass == 20
        play_song :tune
      end
    end
    loud = played(program, 40).loudest_each_frame

    assert_operator loud[12, 6].max, :<, 100
    assert_operator loud[30, 6].min, :>, 1000
  end

  # Every length a fade can take, from one frame, listened to: loud before it, quiet after, and never louder as it goes.
  def test_a_fade_out_of_any_length_ends_silent_and_never_gets_louder
    [1, 2, 30, 90].each do |length|
      test = self
      program = program_of do
        screen :bitmap
        enable_sound
        test.sound_tune(self)
        pass = var :pass, 0
        game_loop do
          pass += 1
          fade_music_out frames: length if pass == 10
          play_song :tune
        end
      end
      loud = played(program, 10 + length + 20).loudest_each_frame
      fading = loud[10, length + 4]

      assert_operator loud[4, 4].min, :>, 1000, "the music is loud before a fade of #{length}"
      assert_equal fading.sort.reverse, fading, "a fade of #{length} never gets louder"
      assert_operator loud.last(8).max, :<, 100, "a fade of #{length} ends silent"
    end
  end

  def test_a_fade_in_brings_the_music_back_over_its_length
    [1, 30, 90].each do |length|
      test = self
      program = program_of do
        screen :bitmap
        enable_sound
        test.sound_tune(self)
        pass = var :pass, 0
        game_loop do
          pass += 1
          music_volume 0 if pass == 1
          fade_music_in frames: length if pass == 10
          play_song :tune
        end
      end
      loud = played(program, 10 + length + 20).loudest_each_frame
      rising = loud[10, length + 4]

      assert_operator loud[4, 4].max, :<, 100, "the music is silent before a fade in of #{length}"
      assert_equal rising.sort, rising, "a fade in of #{length} never gets quieter"
      assert_operator loud.last(8).min, :>, 1000, "a fade in of #{length} ends as loud as written"
    end
  end

  def test_the_middle_of_a_fade_is_between_loud_and_silent
    test = self
    program = program_of do
      screen :bitmap
      enable_sound
      test.sound_tune(self)
      pass = var :pass, 0
      game_loop do
        pass += 1
        fade_music_out frames: 60 if pass == 10
        play_song :tune
      end
    end
    loud = played(program, 90).loudest_each_frame

    assert_operator loud[40], :<, loud[8] * 0.8
    assert_operator loud[40], :>, 100
  end

  # A fade that goes on while another song starts: the new song comes in at the level the fade has reached.
  def test_a_fade_goes_on_across_a_change_of_song
    program = program_of do
      screen :bitmap
      enable_sound
      song(:low) { tempo 120 and voice(:lead) { |v| 8.times { v.note :C3, :whole } } }
      song(:high) { tempo 120 and voice(:lead) { |v| 8.times { v.note :C5, :whole } } }
      pass = var :pass, 0
      game_loop do
        pass += 1
        fade_music_out frames: 60 if pass == 10
        if pass < 40
          play_song :low
        else
          play_song :high
        end
      end
    end
    loud = played(program, 90).loudest_each_frame

    assert_operator loud[4, 4].min, :>, 1000
    assert_operator loud.last(8).max, :<, 100
    assert_operator loud[44, 4].max, :<, loud[4] * 0.6, "the second song starts part way down the fade"
  end

  def test_a_song_started_after_a_fade_out_is_quiet_until_the_music_comes_back
    program = program_of do
      screen :bitmap
      enable_sound
      song(:tune) { tempo 120 and voice(:lead) { |v| 8.times { v.note :C4, :whole } } }
      pass = var :pass, 0
      game_loop do
        pass += 1
        music_volume 0 if pass == 1
        play_song :tune if pass >= 5
        stop_music if pass == 20
        play_song :tune if pass == 22
        music_volume 100 if pass == 40
      end
    end
    loud = played(program, 60).loudest_each_frame

    assert_operator loud[8, 30].max, :<, 100
    assert_operator loud[45, 10].min, :>, 1000
  end

  def test_stopping_the_music_during_a_fade_and_starting_it_again_plays_as_the_interpreter_does
    program = program_of do
      screen :bitmap
      enable_sound
      song(:tune) { tempo 120 and voice(:lead) { |v| 8.times { v.note :C4, :whole } } }
      pass = var :pass, 0
      game_loop do
        pass += 1
        fade_music_out frames: 40 if pass == 5
        play_song :tune if pass < 15 || pass > 20
        stop_music if pass == 15
      end
    end
    loud = played(program, 80).loudest_each_frame

    assert_operator loud[4], :>, 1000
    assert_operator loud[20, 3].max, :<, 100
  end

  def test_a_held_song_follows_a_volume_set_while_it_waits
    program = program_of do
      screen :bitmap
      enable_sound
      song(:tune) { tempo 120 and voice(:lead) { |v| 8.times { v.note :C4, :whole } } }
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :tune
        hold_music if pass == 8
        music_volume 20 if pass == 12
        music_volume 100 if pass == 24
        release_music if pass == 30
      end
    end
    loud = played(program, 50).loudest_each_frame

    assert_operator loud[5, 2].min, :>, 1000
    assert_operator loud[16, 6].max, :<, loud[5] / 2
    assert_operator loud[28, 2].min, :>, 1000
  end

  # Beeps and sound effects are not the music: they keep their own volume while the music is faded out.
  def test_a_beep_and_a_sound_effect_sound_while_the_music_is_silent
    effect = Score.new(parts: [Score::Part.new(plays: nil, notes: [Score::Note.new(at: 0, key: 84, length: 40)])],
                       tempo: 150, ticks_per_beat: 4, priority: 1)
    test = self
    program = program_of do
      screen :bitmap
      enable_sound
      test.sound_tune(self)
      sfx = sound_effects :sfx, [effect]
      pass = var :pass, 0
      game_loop do
        pass += 1
        music_volume 0 if pass == 1
        play_song :tune
        beep 880, volume: 15, decay: :slow if pass == 10
        sfx.play 0 if pass == 30
      end
    end
    loud = played(program, 80).loudest_each_frame

    assert_operator loud[2, 5].max, :<, 100, "the music is silent"
    assert_operator loud[11, 6].max, :>, 1000, "the beep is heard"
    assert_operator loud[32, 10].max, :>, 1000, "the effect is heard"
  end

  # A beep and an effect while the music is being faded: the fade does not reach them.
  def test_a_beep_during_a_fade_keeps_its_volume
    test = self
    program = program_of do
      screen :bitmap
      enable_sound
      test.sound_tune(self)
      pass = var :pass, 0
      game_loop do
        pass += 1
        fade_music_out frames: 40 if pass == 5
        play_song :tune
        beep 880, volume: 15 if pass == 30
      end
    end
    loud = played(program, 60).loudest_each_frame

    assert_operator loud[31, 6].max, :>, 1000
  end

  def test_a_wave_part_a_fading_note_and_two_square_parts_follow_the_volume_as_the_interpreter_does
    program = program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 240
        voice(:lead) { |v| 8.times { |i| v.note(i.even? ? :C4 : :E4, :eighth, decay: :slow) } }
        voice(:second) { |v| 4.times { v.note :G3, :quarter, volume: 9 } }
        voice(:bass, plays: :triangle) { |v| 4.times { |i| v.note(:C3, :quarter); v.rest :eighth if i == 1 } }
      end
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :tune
        music_volume 60 if pass == 6
        fade_music_out frames: 30 if pass == 20
        fade_music_in frames: 5 if pass == 70
      end
    end
    run = played(program, 100)

    assert_includes run.audio.map(&:first), :loudness
  end

  def test_a_song_that_plays_once_and_ends_while_faded_stays_as_the_interpreter_has_it
    notes = [Score::Note.new(at: 0, key: 60, length: 3), Score::Note.new(at: 4, key: 64, length: 3)]
    once = Score.new(parts: [Score::Part.new(plays: nil, notes: notes)], tempo: 150, ticks_per_beat: 4, length: 8, plays_once: true)
    program = program_of do
      screen :bitmap
      enable_sound
      music = songs :music, [once]
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0
        music_volume 50 if pass == 2
        fade_music_out frames: 10 if pass == 4
      end
    end
    run = played(program, 60)

    assert_includes run.audio, [:stop_music]
  end

  # An effect takes the voice the song plays on, and the music volume no longer reaches it while the effect has it.
  def test_a_voice_a_sound_effect_holds_is_not_reached_by_the_music_volume
    effect = Score.new(parts: [Score::Part.new(plays: nil, notes: [Score::Note.new(at: 0, key: 84, length: 160)])],
                       tempo: 150, ticks_per_beat: 4, priority: 1)
    test = self
    program = program_of do
      screen :bitmap
      enable_sound
      test.sound_tune(self)
      sfx = sound_effects :sfx, [effect]
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :tune
        sfx.play 0 if pass == 10
        music_volume 20 if pass == 30
      end
    end
    run = played(program, 60)
    loud = run.loudest_each_frame

    assert_operator loud[20, 8].min, :>, 1000
    assert_operator loud[40, 10].min, :>, loud[20] * 0.9, "the effect keeps its own volume"
    assert_equal 1, run.audio.count { |entry| entry.first == :loudness }, "only the song's first note was set at a level"
  end

  # Voices that rest and strike again while the volume moves: the interpreter writes each held note in the order
  # the voices first held one, and the card is checked to log the same.
  def test_voices_that_rest_and_strike_again_follow_a_moving_volume_in_the_order_the_interpreter_does
    program = program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 240
        voice(:lead) { |v| 8.times { v.rest :eighth; v.note :C4, :eighth } }
        voice(:second) { |v| 8.times { v.note :E4, :eighth; v.rest :eighth; v.note :G4, :sixteenth, decay: :fast } }
        voice(:bass, plays: :triangle) { |v| 8.times { v.note :C3, :quarter; v.rest :sixteenth } }
      end
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :tune
        music_volume((pass * 7) % 101) if pass % 3 == 0
      end
    end
    run = played(program, 120)

    assert_operator run.audio.count { |entry| entry.first == :loudness }, :>, 30
  end

  def test_a_song_started_after_the_volume_moved_plays_at_the_volume
    program = program_of do
      screen :bitmap
      enable_sound
      song(:low) { tempo 120 and voice(:lead) { |v| 8.times { v.note :C3, :whole } } }
      song(:high) { tempo 120 and voice(:lead) { |v| 8.times { v.note :C5, :whole } } }
      pass = var :pass, 0
      game_loop do
        pass += 1
        music_volume 30 if pass == 15
        if pass < 30
          play_song :low
        else
          play_song :high
        end
      end
    end
    loud = played(program, 60).loudest_each_frame

    assert_operator loud[6, 4].min, :>, 1000
    assert_operator loud[40, 10].max, :<, loud[6] * 0.6
  end

  # A part whose own decay is set rings on a rest too, so the volume does not reach its voice until its next note,
  # and the voices that did hold a note are written in the order the interpreter has them.
  def test_a_part_with_a_decay_of_its_own_that_rests_is_not_held_for_a_new_volume
    program = program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 120
        voice(:lead) { |v| v.decay :slow and v.rest :quarter and v.note(:C4, :whole, decay: :none) and v.note(:C4, :whole, decay: :none) }
        voice(:second) { |v| v.note :E4, :whole and v.note :E4, :whole }
      end
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :tune
        music_volume 50 if pass == 40
      end
    end
    run = played(program, 45)

    assert_operator run.audio.count { |entry| entry.first == :loudness }, :>, 3
  end

  # The cost of the volume, in work. A song of three parts that strike a note every few frames is played with a
  # busy loop after each pass, and the most turns of that loop a pass can have and still end in its frame is
  # found by playing the game in DOSBox, with the volume moving every frame and without a volume. The turns
  # are measured as the test runs, never written down: how long a turn takes is the lowering's, and it gets
  # quicker.
  #
  # Budget: the volume may take 1% of the frame from the work, about 220 turns of the busy loop. No other PC game's
  # player has been measured here to hold ours to, so the budget is written down from the work: one level check a
  # frame and, in a frame the level moved, one register write for each voice holding a note (three here, the most a
  # song has). Measured at 50 turns of resolution the volume adds less than the resolution (22163 turns with and
  # without), so 1% is more than four times what is measured, and a regression of that size fails.
  LEAST_TURNS = 2_000
  MOST_TURNS = 60_000
  TURNS_RESOLUTION = 50
  FRAMES_PLAYED = 30
  BUDGET_SHARE = 0.01

  private def song_game(turns, volume:)
    program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 240
        voice(:lead) { |v| 60.times { v.note :C4, :sixteenth } }
        voice(:second) { |v| 60.times { v.note :E4, :sixteenth } }
        voice(:bass, plays: :triangle) { |v| 60.times { v.note :C3, :sixteenth } }
      end
      pass = var :pass, 0
      work = var :work, 0
      game_loop do
        pass += 1
        play_song :tune
        music_volume pass % 100 if volume
        repeat(turns) { work += 1 } if pass > 4
      end
    end
  end

  # Whether every pass from the fifth to the twenty-fourth ended in the frame it began in.
  private def pass_fits_its_frame?(turns, volume:)
    run = DOS::HeadlessRun.new
    run.run(song_game(turns, volume: volume), frames: FRAMES_PLAYED)
    (5..24).all? { |pass| run.frames_took(pass) == 1 }
  end

  # The most turns whose pass fits its frame, to within TURNS_RESOLUTION: a bisection from a count that fits to one
  # that does not.
  private def most_turns_in_a_frame(volume:)
    fits = LEAST_TURNS
    over = MOST_TURNS
    assert pass_fits_its_frame?(fits, volume: volume), "#{fits} turns should fit a frame"
    refute pass_fits_its_frame?(over, volume: volume), "#{over} turns should not fit a frame"
    while over - fits > TURNS_RESOLUTION
      middle = (fits + over) / 2
      pass_fits_its_frame?(middle, volume: volume) ? fits = middle : over = middle
    end
    fits
  end

  def test_a_frame_of_music_with_a_volume_that_moves_costs_under_a_hundredth_of_a_frame
    without = most_turns_in_a_frame(volume: false)
    with = most_turns_in_a_frame(volume: true)

    assert_operator without, :>, 10_000, "a frame of this song leaves room for work"
    assert_operator without - with, :<=, (without * BUDGET_SHARE) + TURNS_RESOLUTION,
                    "the volume took #{without - with} of #{without} turns"
  end
end
