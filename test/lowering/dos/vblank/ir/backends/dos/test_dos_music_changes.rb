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

  # ### Silent notes
  #
  # A note of volume 0 sounds nothing, and its vibrato and slide must not change that. On the AdLib the pitch's high
  # bits share a register with the key bit, so every write that moves the pitch must carry the key bit the note was
  # struck with, which is off for a silent note.
  def silent_after_a_loud_note(feature)
    test = self
    program_of do
      screen :bitmap
      enable_sound
      test.silent_note_tune(self, feature)
      game_loop { play_song :tune }
    end
  end

  # Public because a game block calls it back (test = self).
  def silent_note_tune(builder, feature)
    builder.song :tune do
      tempo 120
      voice(:lead) do |v|
        v.note 440, :whole
        case feature
        when :vibrato then v.note 440, :whole, volume: 0, vibrato: { depth: 15, speed: 4, after: 0 }
        else v.note 440, :whole, volume: 0, slide_down: :slow
        end
      end
    end
  end

  def test_a_silent_note_with_a_vibrato_stays_silent
    run = played(silent_after_a_loud_note(:vibrato), 220)
    # A whole note at tempo 120 is about 130 frames of this card, and the voice is let go after it.
    assert_equal 0, run.loudest_each_frame.drop(140).max
    assert_operator run.audio.count { |entry| entry.first == :wobble }, :>, 3, "the vibrato is still logged"
  end

  def test_a_silent_note_that_slides_stays_silent
    run = played(silent_after_a_loud_note(:slide), 220)

    assert_equal 0, run.loudest_each_frame.drop(140).max
  end

  # ### Slides
  #
  # The first square voice slides its own pitch on the Advance: every `every` 128ths of a second it moves the pitch
  # number by itself shifted down `shift` places (Audio::PitchSlide). The expected pitches here are counted from that
  # description by hand, a frame's share of 128ths at a time, and not from the lowering's tables.
  SLIDE_FRAME_TICKS = VBlank::IR::Tunes::COUNTED_A_FRAME
  TOP = VBlank::Audio::PitchSlide::COUNT_TOP

  # The pitch of the voice at the end of each of the note's frames, in hertz, or nil once the voice runs off the top
  # and goes silent (the card's own highest pitch is about 6 kHz, so a pitch above that is played at it): +frames+ of a note struck at +hertz+, sliding +direction+ by +shift+ every +every+ 128ths.
  private def slid_pitches(hertz, direction, every, shift, frames)
    count = TOP - (131_072.0 / hertz).round
    steps_before = 0
    (1..frames).map do |frame|
      steps = ((frame * SLIDE_FRAME_TICKS) >> 7) / every
      (steps - steps_before).times do
        next if count.nil?

        by = count >> shift
        count = direction == :down ? count - by : count + by
        # The voice looks one step ahead after each step, and switches off where the next would pass the top.
        count = nil if direction == :up && count + (count >> shift) >= TOP
      end
      steps_before = steps
      count && 131_072.0 / (TOP - count)
    end
  end

  # Public because a game block calls it back (test = self).
  def sliding_tune(builder, direction, every, shift)
    builder.song :tune do
      tempo 120
      voice(:lead) { |v| v.note 440, :whole, "slide_#{direction}": { every: every, shift: shift } }
    end
  end

  private def slide_game(direction, every: 3, shift: 5)
    test = self
    program_of do
      screen :bitmap
      enable_sound
      test.sliding_tune(self, direction, every, shift)
      game_loop { play_song :tune }
    end
  end

  # The audio lags the player by a few frames, so a frame's pitch is found among the expected ones a few frames back.
  # A frame where a step lands holds two pitches and has no one pitch to read, so it is passed over, as long as most
  # of the frames are read.
  private def follows_the_slide?(run, expected, from:, to:)
    heard = (from..to).map { |frame| [frame, run.pitch_each_frame[frame]] }.reject { |_, hertz| hertz.nil? }
    return false if heard.size < (to - from + 1) * 0.6

    heard.all? do |frame, hertz|
      # A pitch read while a step lands is between the two pitches either side of it.
      (2..6).any? do |lag|
        wanted = expected[frame - lag - 1]
        before = expected[frame - lag - 2] || wanted
        wanted && hertz.between?([wanted, before].min * 0.92, [wanted, before].max * 1.08)
      end
    end
  end

  def test_a_note_that_slides_down_falls_in_pitch_as_the_voice_counts_it
    run = played(slide_game(:down), 50)
    expected = slid_pitches(440, :down, 3, 5, 50)

    assert_operator run.pitch_each_frame[40], :<, run.pitch_each_frame[8] * 0.6
    assert follows_the_slide?(run, expected, from: 8, to: 40), run.pitch_each_frame.map { |hertz| hertz&.round }.inspect
  end

  def test_a_note_that_slides_up_climbs_and_then_goes_silent_off_the_top
    run = played(slide_game(:up, every: 7, shift: 5), 70)
    expected = slid_pitches(440, :up, 7, 5, 70)
    silent_from = expected.index(nil)

    assert silent_from, "the slide runs off the top"
    assert_operator run.pitch_each_frame[8], :<, run.pitch_each_frame[silent_from - 3]
    audible = expected.take(silent_from).rindex { |hertz| hertz < 5000 }
    assert follows_the_slide?(run, expected, from: 8, to: audible + 2), run.pitch_each_frame.map { |hertz| hertz&.round }.inspect
    assert_operator run.loudest_each_frame[silent_from + 10], :<, 100, "the voice is silent once it has run off the top"
    assert_operator run.loudest_each_frame[silent_from - 8], :>, 1000
  end

  def test_every_slide_the_voice_has_plays_as_the_interpreter_logs_its_note
    (1..7).each do |every|
      [1, 4, 7].each do |shift|
        %i[up down].each do |direction|
          run = played(slide_game(direction, every: every, shift: shift), 20)
          struck = run.audio.find { |entry| entry.first == :voice }

          assert_equal VBlank::Audio::PitchSlide.new(direction: direction, every: every, shift: shift), struck[6],
                       "the voice is told the slide the game named"
          assert run.opl_writes.any? { |_, register, value| register == KEY_REGISTER_OF_FIRST_SQUARE_VOICE && value.anybits?(0x20) }, "and its note is struck"
        end
      end
    end
  end

  def test_a_slide_goes_on_beside_a_music_volume_that_moves_and_under_a_hold
    test = self
    program = program_of do
      screen :bitmap
      enable_sound main_volume: 80
      test.sliding_tune(self, :down, 3, 5)
      pass = var :pass, 0
      game_loop do
        pass += 1
        music_volume 50 if pass == 10
        play_song :tune
        hold_music if pass == 20
      end
    end
    run = played(program, 50)

    assert_operator run.pitch_each_frame[16], :>, run.pitch_each_frame[40], "the slide goes on under a hold, as the voice does by itself"
  end

  # A sound effect that takes the first square voice slides on it, and the song's slide there ends where the
  # interpreter ends it.
  def test_a_sound_effect_slides_on_the_voice_it_takes_from_a_sliding_song
    effect = VBlank::Audio::Score.new(
      parts: [VBlank::Audio::Score::Part.new(plays: nil,
                                             notes: [VBlank::Audio::Score::Note.new(at: 0, key: 84, length: 40, slide_down: { every: 3, shift: 5 })])],
      tempo: 150, ticks_per_beat: 4, priority: 1
    )
    test = self
    program = program_of do
      screen :bitmap
      enable_sound
      test.sliding_tune(self, :down, 7, 6)
      sfx = sound_effects :sfx, [effect]
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :tune
        sfx.play 0 if pass == 8
      end
    end
    run = played(program, 60)

    assert_equal 2, run.audio.count { |entry| entry.first == :voice && entry[6] }
  end

  # An FM voice has no width of pulse, so a shape that steps is not heard: the note holds its pitch and loudness as
  # one without, and the log still says each step, as the interpreter does.
  def test_a_note_that_steps_its_shape_is_logged_and_sounds_as_one_that_does_not
    test = self
    game = lambda do |duty|
      program_of do
        screen :bitmap
        enable_sound
        test.duty_tune(self, duty)
        game_loop { play_song :tune }
      end
    end
    stepping = played(game.call(%i[eighth quarter half quarter]), 40)
    plain = played(game.call(:half), 40)

    assert_operator stepping.audio.count { |entry| entry.first == :duty }, :>=, 3
    assert_equal 0, plain.audio.count { |entry| entry.first == :duty }
    assert_equal plain.pitch_each_frame, stepping.pitch_each_frame
    assert_equal plain.loudest_each_frame, stepping.loudest_each_frame
  end

  # Public because a game block calls it back (test = self).
  def duty_tune(builder, duty)
    builder.song :tune do
      tempo 120
      voice(:lead) { |v| v.note 440, :whole, duty: duty }
    end
  end

  # ### Swells
  #
  # A swelling note starts at the loudness it is written at and climbs one loudness every `swell` 64ths of a second
  # until it is full (IR::Tunes::Swell). The AdLib has no climbing envelope to a level it names, so the player writes the
  # carrier's level for each loudness the note reaches. The frames those writes fall on are counted here by hand: a frame
  # is 274 of the 256 counted in a 64th, so a swell of step 3 reaches a loudness after the frames it takes 274 a frame to
  # pass 768 times that loudness.
  CARRIER_LEVEL_OF_FIRST_SQUARE_VOICE = 0x44
  KEY_REGISTER_OF_FIRST_SQUARE_VOICE = 0xB1

  # Public because a game block calls it back (test = self).
  def swelling_tune(builder, step, written: 0)
    builder.song :tune do
      tempo 120
      voice(:pad) { |v| v.volume written; v.note 440, :whole, swell: step }
    end
  end

  private def swell_game(step, main_volume: nil, written: 0, &between)
    test = self
    program_of do
      screen :bitmap
      main_volume ? enable_sound(main_volume: main_volume) : enable_sound
      test.swelling_tune(self, step, written: written)
      pass = var :pass, 0
      game_loop do
        pass += 1
        instance_exec(pass, &between) if between
        play_song :tune
      end
    end
  end

  # [frame, level] of each carrier level write after the note struck: the climb, and what else the note wrote.
  private def level_writes(run)
    struck = run.opl_writes.find { |_, register, value| register == KEY_REGISTER_OF_FIRST_SQUARE_VOICE && value.anybits?(0x20) }.first
    writes = run.opl_writes.select { |_, register, _| register == CARRIER_LEVEL_OF_FIRST_SQUARE_VOICE }
    # The frame before is the song coming on, which silences the voice.
    [struck, writes.map { |frame, _, value| [frame - struck, value] }.reject { |frame, _| frame.negative? }]
  end

  # The [frames after the strike, level] pairs a swell of +step+ climbs through from loudness +from+, counted by hand.
  private def climb_of(step, from, main_volume: nil, frames: 120)
    previous = from
    (1..frames).filter_map do |counted_frames|
      volume = [from + ((VBlank::IR::Tunes::COUNTED_A_FRAME * counted_frames) / (step * 256)), 15].min
      next if volume == previous

      previous = volume
      [counted_frames - 1, VBlank::Audio::OPL2.level_for(volume, main_volume: main_volume)]
    end
  end

  def test_a_swelling_note_climbs_a_loudness_at_the_frames_the_voice_counts_it
    run = played(swell_game(3), 80)
    _, writes = level_writes(run)

    assert_equal [[0, VBlank::Audio::OPL2.level_for(0)], *climb_of(3, 0)], writes
  end

  def test_a_swelling_note_that_climbs_a_step_a_frame_is_counted_with_the_carried_part
    run = played(swell_game(1), 40)
    _, writes = level_writes(run)

    assert_equal [[0, VBlank::Audio::OPL2.level_for(0)], *climb_of(1, 0)], writes
  end

  def test_a_swelling_note_climbs_from_the_volume_it_is_written_at
    run = played(swell_game(2, written: 9), 80)
    _, writes = level_writes(run)

    assert_equal [[0, VBlank::Audio::OPL2.level_for(9)], *climb_of(2, 9)], writes
  end

  def test_a_swelling_note_climbs_under_a_main_volume
    run = played(swell_game(3, main_volume: 80), 80)
    _, writes = level_writes(run)

    assert_equal [[0, VBlank::Audio::OPL2.level_for(0, main_volume: 80)], *climb_of(3, 0, main_volume: 80)], writes
  end

  def test_a_swelling_note_goes_on_climbing_while_the_music_is_held
    run = played(swell_game(3) { |pass| hold_music if pass == 5 }, 80)
    _, writes = level_writes(run)

    assert_equal [[0, VBlank::Audio::OPL2.level_for(0)], *climb_of(3, 0)], writes
  end

  def test_the_loudness_heard_climbs_with_the_swell_and_stops_at_full
    run = played(swell_game(3), 80)
    heard = run.loudest_each_frame
    first = heard.index { |loudness| loudness.positive? }

    assert first, "the note is heard once it has climbed a step"
    window = heard.drop(first).take(48)
    assert_equal window.sort, window, "never quieter as it climbs"
    assert_operator window.last, :>, window.first * 4
    assert_equal heard.last, heard[first + 50], "full at the end of its climb: the same loudness as it ends"
  end

  def test_a_swelling_note_stops_at_the_loudness_the_music_volume_lets_a_note_be
    run = played(swell_game(1) { |pass| music_volume 50 if pass == 1 }, 60)
    _, writes = level_writes(run)
    ceiling = VBlank::IR::Tunes.ceiling(VBlank::IR::Tunes::FULL_LEVEL / 2)
    levels = writes.map(&:last)

    assert_equal 7, ceiling
    assert_equal VBlank::Audio::OPL2.level_for(ceiling), levels.min, "no write is louder than the ceiling"
    assert_equal VBlank::Audio::OPL2.level_for(ceiling), levels.last, "and it stays there"
    assert_equal 1, levels.count(VBlank::Audio::OPL2.level_for(ceiling)), "and is written there once"
  end

  # The voice's sweep goes on while the note sounds, and a held tune leaves the note sounding, so a slide goes on past
  # the frames its note was written for.
  def test_a_slide_goes_on_past_the_end_of_its_note_while_the_music_is_held
    program = program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 120
        voice(:lead) { |v| 4.times { v.note 880, :eighth, slide_down: { every: 3, shift: 5 } } }
      end
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :tune
        hold_music if pass == 4
      end
    end
    run = played(program, 90)
    expected = slid_pitches(880, :down, 3, 5, 90)

    assert follows_the_slide?(run, expected, from: 10, to: 80), run.pitch_each_frame.map { |hertz| hertz&.round }.inspect
    assert_operator run.pitch_each_frame[80], :<, run.pitch_each_frame[30] * 0.6, "still falling long after the eighth note's frames"
  end

  # A song's swelling note that also slides is struck at its loudness under the music volume, and climbs on from there
  # (a sliding note is not held at the volume's ceiling, since striking it again would start the slide over).
  def test_a_sliding_swelling_note_under_a_music_volume_climbs_from_the_loudness_it_is_struck_at
    program = program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 120
        voice(:pad) { |v| v.volume 8; v.note 440, :whole, swell: 3, slide_down: :slow }
      end
      game_loop do
        music_volume 50
        play_song :tune
      end
    end
    run = played(program, 60)
    _, writes = level_writes(run)
    struck_at = 4 # 8 of 15, at half the music volume

    assert_equal VBlank::Audio::OPL2.level_for(struck_at), writes.reject { |_, level| level == VBlank::Audio::OPL2.level_for(0) }.first.last
    assert_equal climb_of(3, struck_at), writes.drop_while { |_, level| level != VBlank::Audio::OPL2.level_for(struck_at) }.drop(1)
  end

  # What ChipWrites.difference lets a swell's climb be: levels of loudnesses that rise, nothing more.
  private def climb_difference(levels)
    writes = DOS::ChipWrites.for_entry([:voice, 1, :tune, 440, 0, VBlank::Audio::NoteFade.swelling(3)]).map { |write| [0, write.register, write.value] }
    climbs = levels.each_with_index.map { |volume, frame| [frame + 1, 0x44, VBlank::Audio::OPL2.level_for(volume)] }
    DOS::ChipWrites.difference([[:voice, 1, :tune, 440, 0, VBlank::Audio::NoteFade.swelling(3)]], writes + climbs, frames_played: 40)
  end

  def test_difference_allows_a_swell_whose_levels_rise
    assert_nil climb_difference([1, 2, 5, 15])
  end

  def test_difference_refuses_a_swell_whose_levels_fall_or_repeat
    assert_includes climb_difference([1, 5, 3]).to_s, "more times than the sound log says"
    assert_includes climb_difference([1, 1]).to_s, "more times than the sound log says"
  end

  # The cost of the walk over the voices, in work. A song of three parts that strike a note every few frames is
  # played with a busy loop after each pass, and the most turns of that loop a pass can have and still end in its
  # frame is found by playing the game in DOSBox, with a vibrato on every part and without. The turns are
  # measured as the test runs, never written down: how long a turn takes is the lowering's.
  #
  # Budget: what a note's vibrato, slide or swell adds to the worst pass of the song may be 1% of the frame, about 220
  # turns of the busy loop. No other PC game's player has been measured here to hold ours to, so the budget is written
  # down from the work: a walk of five voices a frame and, where a swing turns or a step climbs, one group of two
  # register writes. Measured at 50 turns of resolution each adds less than the resolution, so 1% is more than four
  # times what is measured, and a regression of that size fails.
  LEAST_TURNS = 2_000
  MOST_TURNS = 60_000
  TURNS_RESOLUTION = 50
  FRAMES_PLAYED = 30
  BUDGET_SHARE = 0.01

  # +feature+ is nil for a plain song, :vibrato for a vibrato on every part, :slide for a slide on every note of the
  # first part.
  private def three_part_game(turns, feature:)
    vibrato = feature == :vibrato
    slide = feature == :slide
    swell = feature == :swell
    program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 240
        voice(:lead) { |v| (v.vibrato depth: 6, speed: 2, after: 0) if vibrato; 60.times { slide ? v.note(:C4, :sixteenth, slide_down: :slow) : v.note(:C4, :sixteenth, **(swell ? { swell: 3 } : {})) } }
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

  private def pass_fits_its_frame?(turns, feature:)
    run = DOS::HeadlessRun.new
    run.run(three_part_game(turns, feature: feature), frames: FRAMES_PLAYED)
    (5..24).all? { |pass| run.frames_took(pass) == 1 }
  end

  private def most_turns_in_a_frame(feature:)
    fits = LEAST_TURNS
    over = MOST_TURNS
    assert pass_fits_its_frame?(fits, feature: feature), "#{fits} turns should fit a frame"
    refute pass_fits_its_frame?(over, feature: feature), "#{over} turns should not fit a frame"
    while over - fits > TURNS_RESOLUTION
      middle = (fits + over) / 2
      pass_fits_its_frame?(middle, feature: feature) ? fits = middle : over = middle
    end
    fits
  end

  def test_a_frame_of_music_with_a_vibrato_on_every_part_costs_under_a_hundredth_of_a_frame
    without = most_turns_in_a_frame(feature: nil)
    with = most_turns_in_a_frame(feature: :vibrato)

    assert_operator without, :>, 10_000, "a frame of this song leaves room for work"
    assert_operator without - with, :<=, (without * BUDGET_SHARE) + TURNS_RESOLUTION,
                    "the vibrato took #{without - with} of #{without} turns"
  end

  def test_a_frame_of_music_with_a_slide_on_every_note_costs_under_a_hundredth_of_a_frame
    without = most_turns_in_a_frame(feature: nil)
    with = most_turns_in_a_frame(feature: :slide)

    assert_operator without - with, :<=, (without * BUDGET_SHARE) + TURNS_RESOLUTION,
                    "the slide took #{without - with} of #{without} turns"
  end

  def test_a_frame_of_music_with_a_swell_on_every_note_costs_under_a_hundredth_of_a_frame
    without = most_turns_in_a_frame(feature: nil)
    with = most_turns_in_a_frame(feature: :swell)

    assert_operator without - with, :<=, (without * BUDGET_SHARE) + TURNS_RESOLUTION,
                    "the swell took #{without - with} of #{without} turns"
  end
end
