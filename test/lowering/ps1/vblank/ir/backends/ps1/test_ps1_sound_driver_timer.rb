# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A game on its sound driver's timer, played by a PlayStation program's sound program from the line
# timer's interrupt and held to the interpreter's sound, pass by pass (PS1::CheckedRun).
class TestPS1SoundDriverTimer < Minitest::Test
  Game = SoundMomentsGame

  private def assert_plays_as_the_interpreter(frames: 90, **settings)
    program = Game.program(console: :ps1, **settings)
    VBlank::IR::Backends::PS1::CheckedRun.new.run(program, frames: frames) # raises where the two part
  end

  def test_a_song_and_an_effect_named_plainly
    assert_plays_as_the_interpreter(song_on: { 1 => nil }, chime_on: { 12 => nil, 30 => nil })
  end

  def test_a_stop_and_the_song_named_again
    assert_plays_as_the_interpreter(song_on: { 1 => nil, 30 => nil }, stop_on: [20])
  end

  def test_two_effects_of_one_voice_asked_apart
    assert_plays_as_the_interpreter(chime_on: { 4 => nil }, bell_on: { 5 => nil, 40 => nil })
  end

  def test_two_effects_of_a_group
    assert_plays_as_the_interpreter(chime: Game.chime(second: 12, group: :ring), chime_on: { 8 => nil }, bell_on: { 12 => nil })
  end

  def test_the_music_volume_turned_down_while_the_song_plays
    assert_plays_as_the_interpreter(song_on: { 1 => nil }, silent_on: 25)
  end

  def test_the_games_own_beep
    assert_plays_as_the_interpreter(song_on: { 1 => nil }, beep_on: [15, 33])
  end

  def test_an_effect_keyed_only_on_a_tick_of_the_effects
    assert_plays_as_the_interpreter(driver: { interrupts_per_second: Game::WAKES, effects_start: :on_next_tick },
                                    song_on: { 1 => nil }, chime_on: { 7 => nil, 31 => nil, 33 => nil })
  end

  def test_a_song_whose_start_sets_the_tick_count
    assert_plays_as_the_interpreter(driver: { interrupts_per_second: Game::WAKES, tick_count_at_song_start: Rational(1, 4) },
                                    song_on: { 3 => nil, 40 => nil }, stop_on: [30], chime_on: { 12 => nil })
  end

  def test_effects_on_the_songs_tempo
    assert_plays_as_the_interpreter(driver: { interrupts_per_second: Game::WAKES, effects_tempo: :song },
                                    song_on: { 1 => nil }, chime_on: { 12 => nil, 30 => nil })
  end

  def test_ticks_that_stop_while_the_music_is_silent
    assert_plays_as_the_interpreter(driver: { interrupts_per_second: Game::WAKES, silent_music_stops_ticks: true },
                                    song_on: { 1 => nil }, silent_on: 25, chime_on: { 40 => nil })
  end

  def test_a_driver_that_keeps_only_the_last_request
    assert_plays_as_the_interpreter(driver: { interrupts_per_second: Game::WAKES, keeps_last_request: true },
                                    song_on: { 1 => nil }, chime_on: { 12 => nil }, bell_on: { 12 => nil }, stop_on: [30])
  end

  def test_a_driver_that_wakes_several_times_a_frame
    assert_plays_as_the_interpreter(driver: { interrupts_per_second: 300 },
                                    song_on: { 1 => nil }, chime_on: { 12 => nil, 30 => nil })
  end

  def test_a_driver_whose_first_wake_is_named
    assert_plays_as_the_interpreter(driver: { interrupts_per_second: Game::WAKES, first_wake_at: Rational(1, 4) },
                                    song_on: { 1 => nil }, chime_on: { 30 => nil })
  end

  # A row is a moment inside the pass's first frame, so a wake before the pass ends hears the
  # request where the wake's own moment is after the row.
  def test_requests_sent_at_screen_rows
    assert_plays_as_the_interpreter(song_on: { 1 => 20 }, chime_on: { 12 => 30, 30 => 200, 48 => 5, 61 => 240 },
                                    bell_on: { 30 => 40, 61 => nil, 75 => 90 }, frames: 110)
  end

  # A driver that wakes once a frame, three quarters of the way down screen row 30.
  private def wake_late_on_row_30
    console = VBlank::Console.described(:ps1)
    first = ((2 * console.cycles_a_frame) + (Rational(123, 4) * console.cycles_a_line)) / console.cycles_a_second
    { interrupts_per_second: Rational(console.cycles_a_second, console.cycles_a_frame), first_wake_at: first }
  end

  # A row can be a fraction, and the request's moment is that far into the row: before the wake
  # on the same row, or after it.
  def test_a_request_sent_part_way_down_a_row_is_heard_by_a_wake_further_down_that_row
    assert_plays_as_the_interpreter(driver: wake_late_on_row_30, chime_on: { 12 => Rational(61, 2), 40 => Rational(243, 8) })
  end

  def test_a_request_sent_part_way_down_a_row_waits_past_a_wake_higher_up_that_row
    assert_plays_as_the_interpreter(driver: wake_late_on_row_30, chime_on: { 12 => Rational(247, 8), 40 => Rational(309, 10) })
  end

  # Two on one row, sent in the other order from their moments.
  def test_two_requests_on_one_row_are_heard_in_the_order_of_their_moments
    assert_plays_as_the_interpreter(driver: wake_late_on_row_30, chime_on: { 12 => Rational(247, 8) },
                                    bell_on: { 12 => Rational(61, 2) })
  end

  def test_a_second_song_taken_up_from_the_list
    second = Game.tune(ticks_per_beat: 12)
    assert_plays_as_the_interpreter(song_on: { 1 => nil }, second_tune: second, switch_on: 40)
  end

  # One short note, then silence until it is asked for again, so each note's start can be heard
  # in what the console puts out.
  private def beeping_game
    score = VBlank::Audio::Score
    beep = score.new(tempo: 125, ticks_per_beat: 24, length: 4, plays_once: true,
                     parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :C5, length: 2)])])
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      sfx = sound_effects :sfx, { beep: beep }
      count = var(:count, 0)
      game_loop do
        sfx.play :beep if count & 31 == 12
        count.store! count + 1
        wait_vblank
      end
    end
  end

  # How loud a sample is before it counts as sound, and how long the quiet before a note is.
  HEARD_OVER = 400
  QUIET_SAMPLES = 2000

  # What was heard of a cartridge: the samples at which a note starts after a quiet, counted from
  # the blank that ended its first pass, and the samples the emulator puts out in a frame.
  Heard = Data.define(:onsets, :samples_a_frame)

  private def listen_to(cartridge, frames)
    reader = VBlank::Diagnostics::Verifier.new(cartridge, frames: 0)
    samples = 0
    quiet = QUIET_SAMPLES + 1
    frame_before = 0
    anchor = nil
    anchor_frame = nil
    onsets = []
    frames.times do |frame|
      reader.step(1)
      # That blank began the frame before the one the second pass is first seen in.
      if anchor.nil? && reader.var(:count) == 2
        anchor = frame_before
        anchor_frame = frame - 1
      end
      frame_before = samples
      heard = reader.last_frame_samples
      heard = heard.unpack("s<*") if heard.is_a?(String)
      heard.flatten.each_slice(2) do |left, right|
        if left.abs > HEARD_OVER || right.abs > HEARD_OVER
          onsets << samples if quiet > QUIET_SAMPLES
          quiet = 0
        else
          quiet += 1
        end
        samples += 1
      end
    end
    Heard.new(onsets: onsets.map { |onset| onset - anchor },
              samples_a_frame: (samples - anchor).fdiv(frames - anchor_frame))
  ensure
    reader&.close
  end

  # How far after its wake's moment a note is heard, in samples, least and most. In Beetle a note
  # starts about a dozen samples after its wake: the wake's own work, and the distance from the end
  # of the emulator's frame to the blank it is measured from. None may come before its wake.
  LEAST_SAMPLES_AFTER_WAKE = 0
  MOST_SAMPLES_AFTER_WAKE = 40

  # A wake's moment is a place in the screen's frames, so it is turned into samples by the frames
  # the emulator played, whose length is a fraction of a cycle off the description's.
  private def assert_notes_heard_on_their_wakes(frames, at_least:)
    interpreter = Reference.new.run(program_of(&beeping_game), frames: frames)
    notes = interpreter.timed_audio.select { |timed| timed.entry[0] == :note && timed.entry[2].positive? }
    console = VBlank::Console.described(:ps1)
    wakes = notes.map { |timed| (timed.moment - console.cycles_a_frame) / console.cycles_a_frame }
    cartridge = VBlank.build("BEEPS", console: :ps1, out: nil, err: nil, &beeping_game)
    # The console takes some frames to start, so it is played longer, and its notes are counted
    # up to where the interpreter's run ends.
    heard = listen_to(cartridge, frames + 25)
    due = wakes.map { |frame| frame * heard.samples_a_frame }
    onsets = heard.onsets.take_while { |sample| sample <= due.last + MOST_SAMPLES_AFTER_WAKE }

    assert_operator wakes.length, :>=, at_least
    assert_equal wakes.length, onsets.length, "a start heard for each note"
    after = onsets.zip(due).map { |sample, wake| (sample - wake).round }
    said = "samples after the wake, note by note: #{after.each_slice((after.length / 14) + 1).map(&:first)}"

    assert_operator after.min, :>=, LEAST_SAMPLES_AFTER_WAKE, "a note came before its wake; #{said}"
    assert_operator after.max, :<=, MOST_SAMPLES_AFTER_WAKE, "a note came long after its wake; #{said}"
  end

  def test_each_note_is_heard_once_and_on_its_wake
    assert_notes_heard_on_their_wakes(400, at_least: 12)
  end

  # Ten minutes. A wake set a little late each time it is set would be many samples late by the end.
  LONG_GAME_FRAMES = 36_000

  def test_wakes_stay_on_their_moments_in_a_long_game
    assert_notes_heard_on_their_wakes(LONG_GAME_FRAMES, at_least: LONG_GAME_FRAMES / 33)
  end

  # A tune of three voices, a note on every tick of each, for what a wake costs.
  private def three_voice_tune
    score = VBlank::Audio::Score
    notes = ->(key) { (0...8).map { |at| score::Note.new(at: at, key: key, length: 1) } }
    score.new(tempo: 125, length: 8, parts: [score::Part.new(notes: notes.(:C4)), score::Part.new(notes: notes.(:E4)),
                                             score::Part.new(plays: :noise, notes: notes.(:A5))])
  end

  # A game that counts as fast as it can from its fourth pass on, in one pass that never ends, so
  # how far it counts in a frame is what the interrupts left of the frame.
  private def counting_game(sound)
    tune = three_voice_tune
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES if sound == :timer
      music = songs :music, [tune]
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        music.play 0 if count == 0 && sound != :none
        repeat(2_000_000_000) { busy += 1 } if count == 3
        count.store! count + 1
        wait_vblank
      end
    end
  end

  COUNTED_FRAMES = 240

  private def turns_counted(sound)
    cartridge = VBlank.build("COST", console: :ps1, out: nil, err: nil, &counting_game(sound))
    reader = VBlank::Diagnostics::Verifier.new(cartridge, frames: 0)
    reader.step(40)
    from = reader.var(:busy)
    reader.step(COUNTED_FRAMES)
    reader.var(:busy) - from
  ensure
    reader&.close
  end

  MOST_FRAMES_A_WAKE = 1.5

  # What a wake of the driver's timer costs beside what a frame of the same song costs played from
  # the blank, which is a tick a frame, as Sony's sound library ticks its sequencer by default
  # (libsnd, SsSetTickMode with SS_TICK60). A wake does the frame's work and besides it counts the
  # tempos, looks for requests and sets the timer for the next wake, so its budget is a frame of
  # the blank player and half as much again. Each cost is the share of the frames a counting loop
  # lost to it. The wake's share has the blanks' own light wakes in it, which only raises it.
  def test_a_wake_costs_no_more_than_half_as_much_again_as_a_frame_of_the_same_song_from_the_blank
    console = VBlank::Console.described(:ps1)
    idle = turns_counted(:none)
    cycles = COUNTED_FRAMES * console.cycles_a_frame
    lost = ->(turns) { (idle - turns).fdiv(idle) * cycles }
    wakes = cycles * Game::WAKES / console.cycles_a_second
    a_wake = lost.(turns_counted(:timer)) / wakes
    a_frame = lost.(turns_counted(:blank)) / COUNTED_FRAMES

    assert_operator a_frame, :>, 0
    assert_operator a_wake, :<=, MOST_FRAMES_A_WAKE * a_frame, "cycles: a wake #{a_wake.round}, a frame #{a_frame.round}"
  end

  private def program_of(&)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    builder.instance_eval(&)
    builder.finalize_program
    builder.program
  end

  private def assert_game_plays_as_the_interpreter(frames:, &)
    VBlank::IR::Backends::PS1::CheckedRun.new.run(program_of(&), frames: frames)
  end

  # Two effects asked for +asked+ times each on one pass, the loop's turns unknown to the build,
  # then a song named and the music volume turned down on that same pass.
  private def busy_pass_game(asked)
    chime = Game.chime
    tune = Game.tune
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      sfx = sound_effects :sfx, { chime: chime, bell: chime }
      music = songs :music, [tune]
      count = var(:count, 0)
      turns = var(:turns, asked)
      game_loop do
        if count == 10
          repeat(turns) do
            sfx.play :chime
            sfx.play :bell
          end
          music.play 0
          music_volume 40
        end
        count.store! count + 1
        wait_vblank
      end
    end
  end

  # Every one of them waits for the pass to end: none is heard at a wake inside it, and the song
  # and its volume come with the last of the effects.
  def test_every_request_of_a_busy_pass_is_heard_from_the_blank_that_ends_it
    assert_game_plays_as_the_interpreter(frames: 70, &busy_pass_game(20))
  end

  # Which wake hears them is then not the interpreter's, so what is held is that the game plays on
  # and the song asked for last is heard.
  def test_more_requests_in_one_pass_than_the_queue_holds_are_acted_on_early
    assert_plays_on_with_the_song(&busy_pass_game(70))
  end

  # A request waits for a wake, so two passes' requests wait together where no wake comes between.
  private def two_busy_passes_game
    chime = Game.chime
    tune = Game.tune
    proc do
      enable_sound
      sound_driver interrupts_per_second: 55, first_wake_at: 1 # none until long after both passes
      sfx = sound_effects :sfx, { chime: chime, bell: chime }
      music = songs :music, [tune]
      count = var(:count, 0)
      turns = var(:turns, 33)
      game_loop do
        if count >= 3
          if count <= 4
            repeat(turns) do
              sfx.play :chime
              sfx.play :bell
            end
          end
        end
        music.play 0 if count == 4
        count.store! count + 1
        wait_vblank
      end
    end
  end

  def test_two_passes_that_together_ask_for_more_than_the_queue_holds_play_on
    assert_plays_on_with_the_song(&two_busy_passes_game)
  end

  private def assert_plays_on_with_the_song(&)
    run = VBlank::IR::Backends::PS1::HeadlessRun.new.run(program_of(&), frames: 120)

    assert_operator run[:count], :>, 70, "the game plays on"
    assert_includes run.audio_played, [:note, :"music.0", 262]
  end

  # A song named behind an effect on the same pass, so it is not the first request waiting when
  # the pass's end is read.
  private def song_behind_an_effect_game
    chime = Game.chime
    tune = Game.tune
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      sfx = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        if count == 12
          sfx.play :chime
          sfx.play :chime
          music.play 0
        end
        count.store! count + 1
        wait_vblank
      end
    end
  end

  def test_a_song_named_behind_other_requests_of_its_pass_is_the_one_read_back
    interpreter = []
    run = []
    (10..19).each do |frames|
      interpreter << [frames, Reference.new.run(program_of(&song_behind_an_effect_game), frames: frames).music_playing]
      headless = VBlank::IR::Backends::PS1::HeadlessRun.new.run(program_of(&song_behind_an_effect_game), frames: frames)
      run << [frames, headless.music_playing]
    end

    assert_equal interpreter, run
  end

  private def this_frame_game
    tune = Game.tune
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      music = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        music.play 0, this_frame: true if count == 8
        hold_music if count == 45
        release_music if count == 60
        count.store! count + 1
        wait_vblank
      end
    end
  end

  def test_requests_played_where_they_are_asked_and_a_tune_held
    assert_game_plays_as_the_interpreter(frames: 90, &this_frame_game)
  end

  # Wherever the run ends, the last pass included: a request played where it was asked is in the
  # log before its pass is over, and a run ending as that pass waits has to count it.
  def test_a_request_played_where_it_was_asked_is_counted_in_a_run_that_ends_on_its_pass
    (9..12).each do |frames|
      interpreter = Reference.new.run(program_of(&this_frame_game), frames: frames)
      played = VBlank::IR::Backends::PS1::HeadlessRun.new.run(program_of(&this_frame_game), frames: frames).audio_played
      logged = interpreter.audio.reject { |entry| entry[0] == :vblank }

      assert_equal logged, played, "a run of #{frames} frames"
    end
  end

  # The effect asked for on the game's sixth pass, before a loop of +turns+ that makes the pass a
  # long one.
  SLOW_PASS = 5

  private def slow_game(turns)
    chime = Game.chime
    pass_asked = SLOW_PASS
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      sfx = sound_effects :sfx, { chime: chime }
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        if count == pass_asked
          sfx.play :chime
          repeat(turns) { busy += 1 }
        end
        count.store! count + 1
        wait_vblank
      end
    end
  end

  private def frames_of_slow_pass(turns)
    program = VBlank.build("SLOW", console: :ps1, out: nil, err: nil, &slow_game_without_timer(turns))
    reader = VBlank::Diagnostics::Verifier.new(program, frames: 0)
    taken = 0
    600.times do
      reader.step(1)
      count = reader.var(:count)
      break if count > SLOW_PASS

      taken += 1 if count == SLOW_PASS
    end
    taken
  ensure
    reader&.close
  end

  # The same work with no sound in it, which is what the turns are measured on.
  private def slow_game_without_timer(turns)
    pass_asked = SLOW_PASS
    proc do
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        repeat(turns) { busy += 1 } if count == pass_asked
        count.store! count + 1
        wait_vblank
      end
    end
  end

  def test_a_request_early_in_a_pass_of_several_frames_is_heard_from_the_blank_that_ends_it
    turns = [20_000, 40_000, 80_000, 160_000, 320_000].find { |count| frames_of_slow_pass(count) >= 3 }

    refute_nil turns, "a pass of three frames or more"
    assert_game_plays_as_the_interpreter(frames: 40, &slow_game(turns))
  end
end
