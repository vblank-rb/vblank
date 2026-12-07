# frozen_string_literal: true

require "test_helper"

# What a song's note does while it holds on the AdLib, which the player moves a frame at a time (Runtime::Music,
# "What a note can do while it holds"): its vibrato here. DOS::CheckedRun holds the card's writes to the
# interpreter's sound log, but a mistake both could share is only found by listening, so these tests read the
# pitch the card sounded in each frame (HeadlessRun#pitch_each_frame) and compare it to numbers worked out here
# from the Advance's pitch number, which a vibrato counts its steps in (Audio::Vibrato).
class TestDOSMusicChanges < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  private def program_of(&game) = VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos)

  private def played(program, frames)
    run = DOS::CheckedRun.new
    run.run(program, frames: frames)
    run
  end

  # C7 is 2093 Hz, so a pitch number of 131072 / 2093 = 62.6 steps from the top of the range: a vibrato of depth 15
  # moves it 8 steps up (2400 Hz) and 7 down (1883 Hz), worked out here by hand, far enough apart to tell by ear.
  BASE_HZ = 2093.0
  ABOVE_HZ = 2400.0
  BELOW_HZ = 1883.0

  private def kind_of(pitch)
    return unless pitch

    { base: BASE_HZ, above: ABOVE_HZ, below: BELOW_HZ }.find { |_, hertz| (pitch - hertz).abs < hertz * 0.035 }&.first
  end

  # The swings the card sounded, in order, each once: :base, :above, :below, :above... A frame where a swing turns
  # holds both pitches and reads as neither, so only a pitch that lasts two frames counts.
  private def heard_swings(run, from: 0)
    kinds = run.pitch_each_frame.drop(from).map { |pitch| kind_of(pitch) }
    kinds.chunk_while { |a, b| a == b }.select { |run_of| run_of.size >= 2 && run_of.first }.map(&:first)
  end

  # Public because a game block calls it back (test = self).
  def wobbling_tune(builder, depth: 15, speed: 8, after: 6, carries: false)
    builder.song :tune do
      tempo 120
      voice(:lead) do |v|
        v.vibrato depth: depth, speed: speed, after: after, carries: carries
        8.times { v.note 2093, :whole }
      end
    end
  end

  private def vibrato_game(**vibrato)
    test = self
    program_of do
      screen :bitmap
      enable_sound
      test.wobbling_tune(self, **vibrato)
      game_loop { play_song :tune }
    end
  end

  def test_a_wobbling_note_sounds_its_pitch_then_swings_above_and_below_it
    swings = heard_swings(played(vibrato_game, 60))

    assert_equal %i[base above below above below], swings.take(5)
  end

  def test_each_swing_holds_for_its_speed_in_frames
    run = played(vibrato_game(speed: 5, after: 3), 60)
    pitches = run.pitch_each_frame.map { |pitch| kind_of(pitch) }
    above = pitches.each_index.select { |frame| pitches[frame] == :above }

    assert_operator above.size, :>=, 8
    # A swing holds five frames, a frame or so of its start mixed with the swing before.
    assert(above.chunk_while { |a, b| b == a + 1 }.map(&:size).first(2).all? { |frames| frames.between?(4, 5) })
  end

  def test_a_vibrato_of_one_step_moves_the_pitch_a_step_and_the_log_says_so
    run = played(vibrato_game(depth: 1, speed: 4, after: 2), 30)

    assert_includes run.audio, [:wobble, 1, 1]
    assert_includes run.audio, [:wobble, 1, 0]
  end

  def test_the_widest_vibrato_and_the_slowest_swing_play_as_the_interpreter_logs_them
    run = played(vibrato_game(depth: 15, speed: 16, after: 255), 20)

    assert_equal [], run.audio.select { |entry| entry.first == :wobble }, "nothing swings before its wait is over"
    run = played(vibrato_game(depth: 15, speed: 16, after: 0), 40)

    assert_operator run.audio.count { |entry| entry.first == :wobble }, :>=, 2
  end

  def test_every_vibrato_word_plays_as_the_interpreter_logs_it
    [{ depth: :slight, speed: :fast }, { depth: :medium, speed: :medium }, { depth: :wide, speed: :slow }].each do |words|
      run = played(vibrato_game(**words, after: 2), 30)

      assert_operator run.audio.count { |entry| entry.first == :wobble }, :>=, 2, words.inspect
    end
  end

  def test_a_vibrato_that_carries_takes_up_its_swing_on_the_next_note
    test = self
    program = program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 240
        voice(:lead) do |v|
          v.vibrato depth: 15, speed: 6, after: 0, carries: true
          v.note 2093, :quarter
          v.rest :eighth
          v.note 2093, :quarter
          v.rest :half
        end
      end
      test.then { game_loop { play_song :tune } }
    end

    assert_operator played(program, 60).audio.count { |entry| entry.first == :wobble }, :>=, 4
  end

  def test_a_wobbling_note_beside_the_music_volume_is_quieter_and_still_swings
    test = self
    program = program_of do
      screen :bitmap
      enable_sound
      test.wobbling_tune(self)
      game_loop do
        music_volume 40
        play_song :tune
      end
    end
    run = played(program, 60)

    assert_equal %i[above below], heard_swings(run, from: 12).first(2)
    assert_operator run.loudest_each_frame[20..50].max, :<, 8000
  end

  def test_a_wobbling_note_beside_a_main_volume_still_swings
    test = self
    program = program_of do
      screen :bitmap
      enable_sound main_volume: 64
      test.wobbling_tune(self)
      game_loop { play_song :tune }
    end

    assert_equal %i[base above below], heard_swings(played(program, 60)).first(3)
  end

  # A held tune holds its voices still: no swing moves while the music is held, and it goes on when released.
  def test_a_held_tune_does_not_swing_until_it_is_let_go
    test = self
    program = program_of do
      screen :bitmap
      enable_sound
      test.wobbling_tune(self, speed: 4, after: 0)
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :tune
        hold_music if pass == 10
        release_music if pass == 30
      end
    end
    run = played(program, 60)
    wobbles = run.audio.each_index.select { |index| run.audio[index].first == :wobble }

    assert_operator wobbles.size, :>, 4
    pitches = run.pitch_each_frame
    held_window = pitches[18..31].map { |pitch| kind_of(pitch) }.compact.uniq

    assert_equal 1, held_window.size, "a held tune holds its pitch"
  end

  # A beep on the second square voice takes the voice from a wobbling note, as the interpreter has it.
  def test_a_beep_stops_the_wobble_of_the_voice_it_takes
    test = self
    program = program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 120
        voice(:lead) { |v| 8.times { v.note :C5, :whole } }
        voice(:second) do |v|
          v.vibrato depth: 15, speed: 4, after: 0
          8.times { v.note 2093, :whole }
        end
      end
      pass = var :pass, 0
      test.then do
        game_loop do
          pass += 1
          play_song :tune
          beep 880 if pass == 20
        end
      end
    end
    log = played(program, 60).audio
    beeped = log.index { |entry| entry.first == :beep }

    assert log.take(beeped).any? { |entry| entry.first == :wobble }
    assert_empty log.drop(beeped).select { |entry| entry.first == :wobble }
  end

  # A sound effect that outranks the song's voice holds it: the song's wobble does not move there, and the effect's
  # own does, as the interpreter has it.
  def test_a_sound_effect_wobbles_on_the_voice_it_holds
    effect = VBlank::Audio::Score.new(
      parts: [VBlank::Audio::Score::Part.new(plays: nil, vibrato: { depth: 15, speed: 4, after: 0 },
                                             notes: [VBlank::Audio::Score::Note.new(at: 0, key: 96, length: 60)])],
      tempo: 150, ticks_per_beat: 4, priority: 1
    )
    test = self
    program = program_of do
      screen :bitmap
      enable_sound
      test.wobbling_tune(self, speed: 4, after: 0)
      sfx = sound_effects :sfx, [effect]
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :tune
        sfx.play 0 if pass == 15
      end
    end
    run = played(program, 70)

    assert_operator run.audio.count { |entry| entry.first == :wobble }, :>, 6
  end

  # The cost of the walk over the voices, in work. A song of three parts that strike a note every few frames is
  # played with a busy loop after each pass, and the most turns of that loop a pass can have and still end in its
  # frame is found by playing the game in DOSBox, with a vibrato on every part and without. The turns are
  # measured as the test runs, never written down: how long a turn takes is the lowering's.
  #
  # Budget: the vibrato takes under a tenth of the frame, the frame's own share being what the vibrato game's
  # turns come to short of the game without one: a walk of five voices a frame and, where a swing turns, one
  # group of two register writes.
  LEAST_TURNS = 2_000
  MOST_TURNS = 60_000
  TURNS_RESOLUTION = 500
  FRAMES_PLAYED = 30
  BUDGET_SHARE = 0.1

  private def three_part_game(turns, vibrato:)
    program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 240
        voice(:lead) { |v| (v.vibrato depth: 6, speed: 2, after: 0) if vibrato; 60.times { v.note :C4, :sixteenth } }
        voice(:second) { |v| (v.vibrato depth: 6, speed: 2, after: 0) if vibrato; 60.times { v.note :E4, :sixteenth } }
        voice(:bass, plays: :triangle) { |v| (v.vibrato depth: 6, speed: 2, after: 0) if vibrato; 60.times { v.note :C3, :sixteenth } }
      end
      pass = var :pass, 0
      work = var :work, 0
      game_loop do
        pass += 1
        play_song :tune
        repeat(turns) { work += 1 } if pass > 4
      end
    end
  end

  private def pass_fits_its_frame?(turns, vibrato:)
    run = DOS::HeadlessRun.new
    run.run(three_part_game(turns, vibrato: vibrato), frames: FRAMES_PLAYED)
    (5..24).all? { |pass| run.frames_took(pass) == 1 }
  end

  private def most_turns_in_a_frame(vibrato:)
    fits = LEAST_TURNS
    over = MOST_TURNS
    assert pass_fits_its_frame?(fits, vibrato: vibrato), "#{fits} turns should fit a frame"
    refute pass_fits_its_frame?(over, vibrato: vibrato), "#{over} turns should not fit a frame"
    while over - fits > TURNS_RESOLUTION
      middle = (fits + over) / 2
      pass_fits_its_frame?(middle, vibrato: vibrato) ? fits = middle : over = middle
    end
    fits
  end

  def test_a_frame_of_music_with_a_vibrato_on_every_part_costs_under_a_tenth_of_a_frame
    without = most_turns_in_a_frame(vibrato: false)
    with = most_turns_in_a_frame(vibrato: true)

    assert_operator without, :>, 10_000, "a frame of this song leaves room for work"
    assert_operator without - with, :<=, (without * BUDGET_SHARE) + TURNS_RESOLUTION,
                    "the vibrato took #{without - with} of #{without} turns"
  end
end
