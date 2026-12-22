# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# Sound effects struck over a song on the AdLib (DOS::Runtime::Effects). The song and an effect share the
# chip's voices, so a voice an effect takes is silent for the song while the effect sounds, and the effect
# lets it go at its end. DOS::CheckedRun holds the card's writes to the interpreter's sound log, so a test
# that only plays the game checks them; the tests that listen to the card's sound check what both could
# share a mistake about.
class TestDOSSoundEffects < Minitest::Test
  DOS = VBlank::IR::Backends::DOS
  Score = VBlank::Audio::Score

  private def program_of(&game) = VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos)

  private def played(program, frames)
    run = DOS::CheckedRun.new
    run.run(program, frames: frames)
    run
  end

  private def score(notes, **options)
    Score.new(parts: [Score::Part.new(plays: nil, notes: notes)], tempo: 150, ticks_per_beat: 4, **options)
  end

  private def note(at, key, length) = Score::Note.new(at: at, key: key, length: length)

  # One long note of a song, which would sound all through the run.
  private def long_song = score([note(0, 60, 400)])

  private def song_with_effect(effect, asked_on: 10, this_frame: false, effects_first: false, driver: nil)
    tune = long_song
    program_of do
      screen :bitmap
      enable_sound
      sound_driver(**driver) if driver
      sfx = sound_effects :sfx, [effect] if effects_first
      music = songs :music, [tune]
      sfx = sound_effects :sfx, [effect] unless effects_first
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0 if pass == 1
        sfx.play 0, this_frame: this_frame if pass == asked_on
      end
    end
  end

  def test_an_effect_over_a_song_logs_as_the_interpreter_does
    run = played(song_with_effect(score([note(0, 72, 8)], priority: 1)), 120)

    assert_operator run.audio.count { |entry| entry.first == :voice }, :>=, 3
  end

  def test_the_voice_an_effect_takes_stays_quiet_after_it_ends_until_the_song_strikes_again
    with = played(song_with_effect(score([note(0, 72, 8)], priority: 1)), 150)
    without = played(song_with_effect(score([note(0, 72, 8)], priority: 1), asked_on: 1000), 150)

    assert_operator without.loudest_each_frame.last(20).max, :>, 1000, "a song's note goes on without an effect"
    assert_operator with.loudest_each_frame.last(20).max, :<, 100, "the effect let the voice go, and the song's note is not struck again"
    assert_operator with.loudest_each_frame[10, 20].max, :>, 1000, "the effect sounds while it plays"
  end

  def test_an_effect_that_does_not_outrank_the_song_leaves_it_sounding
    tune = score([note(0, 60, 400)], priority: 5)
    effect = score([note(0, 72, 8)], priority: 1)
    program = program_of do
      screen :bitmap
      enable_sound
      music = songs :music, [tune]
      sfx = sound_effects :sfx, [effect]
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0 if pass == 1
        sfx.play 0 if pass == 10
      end
    end
    run = played(program, 150)

    assert_operator run.loudest_each_frame.last(20).max, :>, 1000
  end

  def test_every_priority_a_score_accepts_plays_over_a_song
    [0, 1, 128, 255].each do |priority|
      run = played(song_with_effect(score([note(0, 72, 8)], priority: priority)), 80)

      assert_operator run.audio.count { |entry| entry.first == :voice }, :>=, 2, "priority #{priority}"
    end
  end

  # Two effects of one group, the long one asked for first and the short one on pass 12. Heard on the card, the
  # short one that outranks the long one cuts it off, so the voice is quiet once the short one ends; one that
  # does not outrank it is not played, and the long one sounds on.
  private def group_run(long_priority:, short_priority:)
    long = score([note(0, 60, 40)], priority: long_priority, group: :menu)
    short = score([note(0, 72, 2)], priority: short_priority, group: :menu)
    program = program_of do
      screen :bitmap
      enable_sound
      sfx = sound_effects :sfx, [long, short]
      pass = var :pass, 0
      game_loop do
        pass += 1
        sfx.play 0 if pass == 3
        sfx.play 1 if pass == 12
      end
    end
    played(program, 70)
  end

  def test_an_effect_of_a_group_is_cut_off_by_one_of_higher_priority
    run = group_run(long_priority: 1, short_priority: 2)

    assert_operator run.loudest_each_frame[3, 8].max, :>, 1000, "the long effect sounds first"
    assert_operator run.loudest_each_frame[50, 15].max, :<, 100, "it was cut off, and the short one has ended"
  end

  def test_an_effect_of_a_group_is_not_played_while_one_of_higher_priority_sounds
    run = group_run(long_priority: 2, short_priority: 1)

    assert_operator run.loudest_each_frame[50, 15].min, :>, 1000, "the long effect sounds on"
  end

  def test_an_effect_asked_this_frame_and_a_place_outside_the_list_play_as_the_interpreter_does
    effect = score([note(0, 72, 8)], priority: 1)
    this_frame = played(song_with_effect(effect, this_frame: true), 60)
    outside = program_of do
      screen :bitmap
      enable_sound
      sfx = sound_effects :sfx, [effect]
      pass = var :pass, 0
      which = var :which, 9
      game_loop do
        pass += 1
        sfx.play which if pass == 3
      end
    end

    assert_includes this_frame.audio.map(&:first), :voice
    assert_empty played(outside, 20).audio.select { |entry| entry.first == :voice }
  end

  def test_an_effect_of_two_notes_on_a_rest_and_a_long_length_play_through
    effect = score([note(0, 72, 4), note(6, 0, 2), note(10, 67, 30)], priority: 3)
    run = played(song_with_effect(effect), 200)

    assert_operator run.audio.count { |entry| entry.first == :voice }, :>=, 5
  end

  def test_an_effect_sent_after_rows_is_refused_in_plain_words
    effect = score([note(0, 72, 8)])
    program = program_of do
      screen :bitmap
      enable_sound
      sfx = sound_effects :sfx, [effect]
      game_loop { sfx.play 0, sent_after_rows: 20 }
    end

    error = assert_raises(VBlank::BuildError) { VBlank::IR::Backends::DOS.new.build(program) }
    assert_match(/sent after rows/, error.message)
  end

  def test_an_effect_that_keeps_its_voices_through_rests_is_refused_in_plain_words
    effect = score([note(0, 72, 4), note(6, 0, 2)], keeps_voices: true)
    program = program_of do
      screen :bitmap
      enable_sound
      sfx = sound_effects :sfx, [effect]
      game_loop { sfx.play 0 }
    end

    error = assert_raises(VBlank::BuildError) { VBlank::IR::Backends::DOS.new.build(program) }
    assert_match(/keeps its voices|keep their voices|keeps_voices/, error.message)
  end

  # A frame that has an effect sounding walks every effect the game declares, twice. Budget: 64 effects with one
  # sounding cost less than 2000 loop passes of work (measured in DOSBox at its default speed: the same work,
  # 22000 passes, fits a frame with 1 effect and with 64, and 24000 passes does not fit either), under a tenth
  # of a frame, so the AdLib's sound step leaves the game nine tenths of its frame on a PC.
  def test_a_frame_with_sixty_four_effects_and_one_sounding_fits_the_work_a_frame_with_one_does
    sounding = score([note(0, 72, 400)], priority: 1)
    others = Array.new(63) { |number| score([note(0, 60 + (number % 12), 4)], priority: number % 3) }
    program = program_of do
      screen :bitmap
      enable_sound
      sfx = sound_effects :sfx, [sounding] + others
      pass = var :pass, 0
      work = var :work, 0
      game_loop do
        pass += 1
        sfx.play 0 if pass == 2
        repeat(22_000) { work += 1 } if pass > 4
      end
    end
    run = played(program, 30)

    assert_equal [1], (5..14).map { |pass| run.frames_took(pass) }.uniq
  end

  # An effect on a timer lasts as long as its ticks do, whatever the rate: a second of ticks at 50 a second
  # and at 240 a second (more than three ticks in a frame) end on the same frame, to within one, as heard on
  # the card, where the voice goes quiet.
  private def frame_the_effect_ends_on(rate, interrupts: nil)
    # The driver wakes at the interrupt named, or twice as often as the effect ticks (the tempo is counted on the wakes).
    driver = { interrupts_per_second: interrupts || rate * 2 }
    tempo = rate * 60 / 24
    effect = Score.new(tempo: tempo, ticks_per_beat: 24, length: rate, plays_once: true, priority: 1,
                       parts: [Score::Part.new(notes: [note(0, 72, rate)])])
    run = played(song_with_effect(effect, effects_first: !interrupts.nil?, driver: driver), 160)
    loud = run.loudest_each_frame
    heard = loud.each_index.select { |frame| loud[frame] > 1000 }
    # The song asked for in the first pass starts on the first wake after that pass ends, a wake
    # period and the chip's attack after the retrace, so it is heard in the frame after the one the
    # retrace ends.
    assert_includes 12..13, heard.first, "the song sounds soon after it is asked for"
    loud.each_index.find { |frame| frame > 12 && loud[frame] < 100 }
  end

  def test_an_effect_on_a_timer_ends_when_its_ticks_do_whatever_the_rate
    slow = frame_the_effect_ends_on(50)
    fast = frame_the_effect_ends_on(240)

    refute_nil slow
    assert_in_delta slow, fast, 2
  end

  def test_an_effect_on_a_drivers_interrupt_ends_when_its_ticks_do
    plain = frame_the_effect_ends_on(50)
    interrupt = frame_the_effect_ends_on(50, interrupts: 200)

    assert_in_delta plain, interrupt, 2
  end

  # Ten effects asked at once, each a tick or two longer than the last, then more asked while some
  # still sound: an effect starts on wakes that are ticks of the others, and each wake takes its
  # effects in one walk by rank, whether an effect starts on it or moves on.
  def test_an_effect_starting_while_higher_ranks_move_on_plays_as_the_interpreter_does
    effects = 10.times.to_h do |number|
      length = 5 + (2 * number)
      notes = [note(0, 72, 1), note(length - 3, 67, 1)]
      [:"e#{number}", Score.new(tempo: 125, ticks_per_beat: 24, length: length, plays_once: true, priority: 10 - number,
                                parts: [Score::Part.new(notes: notes)])]
    end
    program = program_of do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 8000 / 96r
      sfx = sound_effects :sfx, effects
      pass = var :pass, 0
      game_loop do
        pass += 1
        effects.each_key { |name| sfx.play name } if pass == 10
        sfx.play :e5 if pass == 14
        if pass == 22
          sfx.play :e8
          sfx.play :e9
        end
      end
    end

    played(program, 140)
  end

  # How many passes a program makes in 100 frames of DOSBox, playing free: the probe holds no pass
  # for a reader, as the checked run does, and a held pass waits for the reader to take it at the
  # next frame, so a pass that is long enough to reach its wait near the retrace takes two frames
  # there that it does not take on a person's PC.
  private def passes_in_a_hundred_free_frames(program)
    exe = VBlank::IR::Backends::DOS.new.build(program)
    Dir.mktmpdir("effects-free") do |dir|
      path = File.join(dir, "GAME.EXE")
      exe.write(path)
      probe = VBlank::Diagnostics::DOSProbe.new(path)
      probe.step(10)
      place = exe.built.runtime.fetch(VBlank::IR::Backends::DOS::Runtime::Frame::PASSES)
      before = probe.read32(place)
      probe.step(100)
      probe.read32(place) - before
    ensure
      probe&.close
    end
  end

  private def sixty_four_timed_effects(sounding_priority:)
    timed = lambda do |notes, priority|
      Score.new(tempo: 600, ticks_per_beat: 24, length: 400, plays_once: true, priority: priority,
                parts: [Score::Part.new(notes: notes)])
    end
    sounding = timed.call([note(0, 72, 400)], sounding_priority)
    [sounding] + Array.new(63) { |number| timed.call([note(0, 60 + (number % 12), 4)], number % 3) }
  end

  # On a timer a wake walks the effects once a side, starting and moving on as it goes. 64 effects
  # on a timer of 480 wakes a second, one sounding, take a wake's share of every pass, and the pass
  # still fits a frame with 21000 turns of a busy loop beside them.
  #
  # Measured in DOSBox playing free (#passes_in_a_hundred_free_frames): wakes played from the
  # timer's interrupt make 100 passes in 100 frames up to 21200 turns and 54 at 21600. Counting the
  # frames of a pass from whole interrupts, as it was before the counter was read, made a pass that
  # reached its wait between the eighth interrupt and the retrace two frames long and made 72 at
  # 20400; the tree that played the wakes where the pass ended made 100 at 20000 and 72 at 20400.
  # The checked run holds each pass for its reader and cannot say: it takes a pass of this many
  # turns for two frames.
  def test_a_frame_with_sixty_four_effects_on_a_timer_fits_the_work_beside_its_wakes
    effects = sixty_four_timed_effects(sounding_priority: 1)
    program = program_of do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 480
      sfx = sound_effects :sfx, effects
      pass = var :pass, 0
      work = var :work, 0
      game_loop do
        pass += 1
        sfx.play 0 if pass == 2
        repeat(21_000) { work += 1 } if pass > 4
      end
    end

    assert_equal 100, passes_in_a_hundred_free_frames(program)
  end

  # A cap on the effects running at once (`effects_at_once:`) looks at the waiting ones only on a
  # wake that can start one, so effects left waiting cost what effects never asked for do. Same
  # budget and measure as above (21000 turns), at 480 wakes a second: one effect sounding through
  # the whole run and 63 asked with it, waiting. Only the one sounds, as played in the checked run.
  def test_a_frame_with_sixty_three_effects_waiting_for_room_fits_the_work_beside_its_wakes
    effects = sixty_four_timed_effects(sounding_priority: 3)
    game = lambda do |turns|
      program_of do
        screen :bitmap
        enable_sound
        sound_driver interrupts_per_second: 480, effects_at_once: 1
        sfx = sound_effects :sfx, effects
        pass = var :pass, 0
        work = var :work, 0
        game_loop do
          pass += 1
          32.times { |which| sfx.play which } if pass == 2
          32.times { |which| sfx.play which + 32 } if pass == 3 # a pass keeps at most 32 requests
          repeat(turns) { work += 1 } if pass > 4
        end
      end
    end

    assert_equal 100, passes_in_a_hundred_free_frames(game.call(21_000))
    assert_equal 1, played(game.call(1_000), 30).audio.count { |entry| entry.first == :sound_effect }
  end

  # An effect held back for room and then asked for `this_frame: true`. The guardrails refuse the
  # request on a timer, so the tree is asked for it after it is made, and the lowering refuses it
  # too: there is no start where it is asked for the cap to agree with.
  def test_a_held_effect_asked_for_this_frame_on_a_timer_is_refused
    effects = [score([note(0, 72, 24)], priority: 1), score([note(0, 60, 4)], priority: 0)]
    program = program_of do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 480, effects_at_once: 1
      sfx = sound_effects :sfx, effects
      pass = var :pass, 0
      game_loop do
        pass += 1
        sfx.play 0 if pass == 3
        sfx.play 1 if pass == 5
        sfx.play 1 if pass == 9
      end
    end
    program.walk.select { |node| node.kind == :play_sound_effect }.last.this_frame = true
    error = assert_raises(VBlank::BuildError) { DOS::HeadlessRun.new.run(program, frames: 20) }

    assert_match(/this_frame/, error.message)
    refute_match(/timer|interrupts_per_second/, error.message)
  end

  def test_an_effect_whose_tempo_count_a_song_start_sets_is_refused_naming_it
    effect = score([note(0, 72, 8)], length: 8)
    program = program_of do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 200, tick_count_at_song_start: 255 / 256r
      sfx = sound_effects :sfx, [effect]
      game_loop { sfx.play 0 }
    end

    error = assert_raises(VBlank::BuildError) { VBlank::IR::Backends::DOS.new.build(program) }
    assert_match(/set by a song's start/, error.message)
  end

  # A song on a sound driver's timer counts its ticks on the driver's wakes, and what the game asks of it
  # (a stop, another song, an effect) is heard by the first wake after the pass that asked.
  def test_a_song_and_its_requests_on_a_timer_play_as_the_interpreter_does
    other = score([note(0, 67, 12)], priority: 3)
    effect = score([note(0, 72, 6)], priority: 1)
    tune = long_song
    program = program_of do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 150
      music = songs :music, [tune, other]
      sfx = sound_effects :sfx, [effect]
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0 if pass == 1
        sfx.play 0 if pass == 14
        music.play 1 if pass == 20
        stop_music if pass == 26
        music.play 0 if pass == 28
      end
    end

    played(program, 60)
  end

  # A song played where it is asked (`this_frame: true`) hears what the pass asked before it, and plays now,
  # between the wakes: the interpreter's SoundProgram#play_here. (The builder refuses an effect asked so.)
  def test_songs_played_this_frame_on_a_timer_play_as_the_interpreter_does
    other = score([note(0, 67, 12)], priority: 3)
    effect = score([note(0, 72, 6)], priority: 1)
    tune = long_song
    program = program_of do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 150
      music = songs :music, [tune, other]
      sfx = sound_effects :sfx, [effect]
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0, this_frame: true if pass == 2
        sfx.play 0 if pass == 9
        music.play 1 if pass == 14
        music.play 0, this_frame: true if pass == 14
        sfx.play 0 if pass == 20
      end
    end

    played(program, 40)
  end

  # The music volume the game left at the end of a pass reaches the notes sounding from the first wake after it,
  # also on a wake that is not a song's tick.
  def test_the_music_volume_on_a_timer_plays_as_the_interpreter_does
    tune = score([note(0, 60, 400), note(0, 64, 400)])
    program = program_of do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 150
      music = songs :music, [tune]
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0 if pass == 1
        music_volume 40 if pass == 12
        music_volume 100 if pass == 24
      end
    end

    played(program, 40)
  end

  # A song whose tempo changes counts its ticks at each stretch's rate: the interpreter's Player#song_step.
  def test_a_song_whose_tempo_changes_on_a_timer_plays_as_the_interpreter_does
    tune = Score.new(parts: [Score::Part.new(plays: nil, notes: (0..40).map { |at| note(at * 4, 60 + (at % 5), 3) })],
                     tempo: [[0, 90], [40, 150], [90, 100]], ticks_per_beat: 4)
    program = program_of do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 150
      music = songs :music, [tune]
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0 if pass == 1
      end
    end

    played(program, 80)
  end

  # The queue holds a pass's requests; one more than it holds stops the game in plain words, never a request
  # silently dropped.
  def test_more_requests_in_a_pass_than_the_queue_holds_stops_the_game_saying_so
    effect = score([note(0, 72, 6)], priority: 1)
    count = VBlank::IR::Backends::DOS::Runtime::Music::QUEUE_MOST + 1
    program = program_of do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 150
      sfx = sound_effects :sfx, [effect]
      game_loop { count.times { sfx.play 0 } }
    end

    error = assert_raises(VBlank::IR::ProgramError) { DOS::HeadlessRun.new.run(program, frames: 3) }
    assert_match(/sound/, error.message)
    assert_match(/#{VBlank::IR::Backends::DOS::Runtime::Music::QUEUE_MOST}/, error.message)
  end
end
