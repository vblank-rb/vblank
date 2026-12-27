# frozen_string_literal: true

require "test_helper"

# An Advance cartridge whose sound driver names a timer (`sound_driver interrupts_per_second:`)
# plays its sound program on a hardware timer's interrupt, a wake at a time as the interpreter's
# program does (IR::Backends::GBA::DriverTimer). What is held to the interpreter here is the frame
# each effect starts in and which song is playing, read off the running cartridge.
class TestGBASoundDriverTimer < Minitest::Test
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  WAKES = 90

  private def game(asked_on:, wakes: WAKES, driver: {}, song_on: nil)
    hit = Score.new(tempo: 75, ticks_per_beat: 48, length: 4, plays_once: true,
                    parts: [Part.new(notes: [Note.new(at: 0, key: :A5, length: 2)])])
    tune = Score.new(tempo: 75, ticks_per_beat: 48, length: 96,
                     parts: [Part.new(plays: :wave, notes: [Note.new(at: 0, key: :C4, length: 48)])])
    VBlank.build("GBATIMER", console: :gba, out: nil, err: nil) do
      screen :bitmap
      sound_driver interrupts_per_second: wakes, **driver
      sfx = sound_effects :sfx, { hit: hit }
      music = songs :music, [tune]
      count = 0
      game_loop do
        asked_on.each { |pass| sfx.play :hit if count == pass }
        music.play 0 if count == (song_on || -1)
        count = count + 1
      end
    end
  end

  # [frame, effects, song] on each frame an effect started or the song changed.
  private def heard_on_cartridge(built, frames)
    reader = VBlank::Diagnostics::Verifier.new(built, frames: frames)
    reader.watch_sound_names
    changes(reader.sound_names_by_frame.map { |f| [f.frame, f.effects, f.song] })
  ensure
    reader&.close
  end

  # The same of the interpreter: the frame each wake that started one is in, numbered as a
  # cartridge's frames are, the one after the blank it follows.
  private def heard_on_interpreter(built, frames)
    player = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: frames)
    frame_length = VBlank::Console::ADVANCE.cycles_a_frame
    player.timed_audio.filter_map do |timed|
      next unless timed.entry[0] == :sound_effect

      [(timed.moment / frame_length).floor + 1, [timed.entry[1]]]
    end
  end

  private def changes(frames) = frames.select { |_, effects, _| effects.any? }.map { |f, effects, _| [f, effects] }

  def test_each_effect_starts_in_the_frame_of_the_wake_that_hears_it
    built = game(asked_on: [3, 20, 41, 77])
    heard = heard_on_cartridge(built, 110)
    wanted = heard_on_interpreter(built, 110)

    assert_equal 4, heard.size, "each ask starts the effect once"
    heard.zip(wanted).each do |(frame, effects), (due, names)|
      assert_equal names, effects
      assert_operator frame, :>=, due, "never before its wake"
      assert_operator frame, :<=, due + 1, "and no later than the frame after"
    end
  end

  def test_a_song_named_on_the_timer_starts
    built = game(asked_on: [], song_on: 5)
    reader = VBlank::Diagnostics::Verifier.new(built, frames: 0)
    reader.watch_sound_names
    reader.step(5)
    before = reader.sound_names_by_frame.map(&:song)
    reader.step(20)

    assert before.none?, "no song before it is named"
    assert reader.sound_names_by_frame.last.song, "the song plays"
  ensure
    reader&.close
  end

  def test_effects_waiting_for_a_tick_start_on_the_wake_of_one
    built = game(asked_on: [10], wakes: 240, driver: { effects_start: :on_next_tick })
    heard = heard_on_cartridge(built, 40)
    wanted = heard_on_interpreter(built, 40)

    assert_equal 1, heard.size
    assert_includes [wanted.first.first, wanted.first.first + 1], heard.first.first
  end

  def test_an_effect_sent_at_a_screen_row_is_heard_by_the_wake_after_that_row
    hit = Score.new(tempo: 75, ticks_per_beat: 48, length: 4, plays_once: true,
                    parts: [Part.new(notes: [Note.new(at: 0, key: :A5, length: 2)])])
    wakes = 240
    built = VBlank.build("GBAROWS", console: :gba, out: nil, err: nil) do
      screen :bitmap
      sound_driver interrupts_per_second: wakes
      sfx = sound_effects :sfx, { hit: hit }
      count = 0
      game_loop do
        sfx.play :hit, sent_after_rows: 10 if count == 12
        sfx.play :hit, sent_after_rows: 140 if count == 30
        count = count + 1
      end
    end
    heard = heard_on_cartridge(built, 50)
    wanted = heard_on_interpreter(built, 50)

    assert_equal 2, heard.size
    heard.zip(wanted).each do |(frame, _), (due, _)|
      assert_operator frame, :>=, due
      assert_operator frame, :<=, due + 1
    end
  end

  # The request list holds 32. A request with a row that finds it full has the list acted on first,
  # and keeps its row through that. Read on the processor's clock: how many screen lines after a
  # blank the effect's voice is first set.
  def test_a_row_request_that_finds_the_list_full_keeps_its_row
    hit = Score.new(tempo: 75, ticks_per_beat: 48, length: 40, plays_once: true,
                    parts: [Part.new(notes: [Note.new(at: 0, key: :A5, length: 30)])])
    quiet = Score.new(tempo: 75, ticks_per_beat: 48, length: 4, plays_once: true,
                      parts: [Part.new(plays: :noise, notes: [Note.new(at: 0, key: :C4, length: 2)])])
    built = VBlank.build("GBAFULL", console: :gba, out: nil, err: nil) do
      screen :bitmap
      sound_driver interrupts_per_second: 477
      sfx = sound_effects :sfx, { hit: hit, quiet: quiet }
      count = 0
      game_loop do
        if count == 12
          repeat(32) { sfx.play :quiet }
          sfx.play :hit, sent_after_rows: 100
        end
        count = count + 1
      end
    end

    lines = line_voice_is_first_set_on(built)

    assert_operator lines, :>=, 100
    assert_operator lines, :<=, 145, "a wake comes every 29 lines"
  end

  private def line_voice_is_first_set_on(built)
    console = VBlank::Console::ADVANCE
    Dir.mktmpdir do |dir|
      path = File.join(dir, "full.gba")
      built.write(path)
      set = ->(core) { (core.bus_read16(VBlank::Console::Hardware::REG_SOUND1CNT_H) >> 12).positive? }
      core = RubyGBAEmulator::Core.new(path)
      frames = (1..60).find { core.run_frame || set.call(core) }
      core.destroy
      core = RubyGBAEmulator::Core.new(path)
      (frames - 2).times { core.run_frame }
      blank = core.global_time
      core.step until set.call(core) || core.global_time - blank > 4 * console.cycles_a_frame
      at = core.global_time
      core.destroy
      ((at - blank) % console.cycles_a_frame) / console.cycles_a_line
    end
  end

  # A recording is mixed from the screen's interrupt and the hardware's first two timers, and a
  # background bent row by row takes an interrupt on every line: the wakes come between them.
  def test_the_wakes_keep_time_beside_a_recording_and_a_bending_background
    hit = Score.new(tempo: 75, ticks_per_beat: 48, length: 8, plays_once: true,
                    parts: [Part.new(plays: :drum, notes: [Note.new(at: 0, key: :C4, length: 6)])])
    wakes = WAKES
    built = VBlank.build("GBAMIXED", console: :gba, out: nil, err: nil) do
      screen :tiled
      sound_driver interrupts_per_second: wakes
      instrument :drum, pcm: [60, -60] * 400, rate: 8000, note: :C4
      sfx = sound_effects :sfx, { hit: hit }
      image(:wall, "#" => :red) { "########\n" * 8 }
      tiles :stone, "#" => :wall
      sea = background :sea, tiles: :stone, map: Array.new(4) { "#" * 8 }
      count = 0
      sea.scroll_each_row { |row| row & 7 }
      game_loop do
        sfx.play :hit if count == 9 || count == 60
        count = count + 1
      end
    end
    heard = heard_on_cartridge(built, 90)
    wanted = heard_on_interpreter(built, 90)

    assert_equal 2, heard.size
    heard.zip(wanted).each do |(frame, _), (due, _)|
      assert_operator frame, :>=, due
      assert_operator frame, :<=, due + 1
    end
  end

  # A tune of three voices, a note on every tick of each, at +tempo+ (150: 120 ticks a second).
  private def three_voices(timer:, playing:, tempo: 150)
    parts = %i[square square wave].map do |kind|
      Part.new(plays: (kind == :wave ? :wave : nil),
               notes: Array.new(48) { |at| Note.new(at: at, key: at.odd? ? :C4 : :E4, length: 1) })
    end
    tune = Score.new(tempo: tempo, ticks_per_beat: 48, length: 48, parts: parts)
    VBlank.build("GBACOST", console: :gba, out: nil, err: nil) do
      screen :bitmap
      sound_driver interrupts_per_second: 121 if timer
      music = songs :music, [tune]
      # `var`: nothing writes it, so a plain number would be a constant, and the write that would
      # keep it adds instructions to the passes this test counts.
      on = var(:on, playing ? 1 : 0)
      game_loop { music.play 0 if on == 1 }
    end
  end

  # The sound on and nothing playing, its loop doing what the measured games' loops do without
  # the song.
  # The beep stands before the loop: a play inside it would add the cost of reading a button to
  # the measure.
  private def silent_game
    VBlank.build("GBACOST", console: :gba, out: nil, err: nil) do
      screen :bitmap
      beep 440 # switches the sound on
      on = 0
      game_loop do
        on = 0 if on == 1
      end
    end
  end

  private def instructions_a_frame(built)
    VBlank::Diagnostics::Profiler.run(built, frames: 120, picture: false).samples_per_frame
  end

  # The budget for a wake is a frame of the same three voices played from the blank, which is how
  # the console's own games ran their sound (MusicPlayer2000's m4aSoundMain, once a frame in the
  # VBlank interrupt: pret's pokeemerald, src/main.c), and four fifths as much again for what only
  # a wake does. A blank's frame rides on an interrupt the game takes anyway, where a wake pays for
  # its own interrupt, the period, the requests due and the two tempo counts; a wake that finds
  # only requests for a later wake must not pay to move them. Both are counted over the same game
  # with no songs at all.
  def test_a_wake_costs_no_more_than_one_and_four_fifths_frames_from_the_blank
    console = VBlank::Console::ADVANCE
    wakes_a_frame = 121.0 * console.cycles_a_frame / console.cycles_a_second
    silent = instructions_a_frame(silent_game)
    a_wake = (instructions_a_frame(three_voices(timer: true, playing: true)) - silent) / wakes_a_frame
    a_frame = instructions_a_frame(three_voices(timer: false, playing: true)) - silent

    assert_operator a_frame, :>, 0
    assert_operator a_wake, :<=, 1.8 * a_frame, "a wake is #{a_wake.round} instructions, a frame #{a_frame.round}"
  end

  # A wake that walks one more tick of the tune pays for the walk and the loop that goes round for
  # it, and no more: counted over the same three voices at two and at three ticks a wake (tempos
  # 300 and 450 on 121 wakes a second), the extra tick cost 0.604 and 0.520 of a blank's frame, so
  # the budget is 0.61 of one, whose walk is the same three voices without an interrupt of its own.
  def test_a_wake_of_a_further_tick_costs_a_little_over_half_a_frame
    console = VBlank::Console::ADVANCE
    wakes_a_frame = 121.0 * console.cycles_a_frame / console.cycles_a_second
    silent = instructions_a_frame(silent_game)
    a_wake = lambda do |tempo|
      (instructions_a_frame(three_voices(timer: true, playing: true, tempo: tempo)) - silent) / wakes_a_frame
    end
    a_frame = instructions_a_frame(three_voices(timer: false, playing: true)) - silent

    assert_operator a_wake.call(450) - a_wake.call(300), :<=, 0.61 * a_frame
    assert_operator a_wake.call(300) - a_wake.call(150), :<=, 0.61 * a_frame
  end

  private def build_refused(driver:)
    hit = Score.new(tempo: 1, ticks_per_beat: 1, length: 4, plays_once: true,
                    parts: [Part.new(notes: [Note.new(at: 0, key: :A5, length: 2)])])
    assert_raises(VBlank::BuildError) do
      VBlank.build("GBAREFUSE", console: :gba, out: nil, err: nil) do
        screen :bitmap
        sound_driver(**driver)
        sfx = sound_effects :sfx, { hit: hit }
        game_loop { sfx.play :hit }
      end
    end
  end

  def test_a_rate_too_slow_for_a_timer_is_refused_with_the_rates_that_work
    error = build_refused(driver: { interrupts_per_second: 1/5r })

    assert_match(/0\.2 times a second/, error.message)
    assert_match(/`interrupts_per_second:` of a whole number from 1 to 477\./, error.message)
  end

  def test_a_first_wake_too_late_for_a_timer_is_refused_with_the_moments_that_work
    error = build_refused(driver: { interrupts_per_second: 90, first_wake_at: 6 })

    assert_match(/first wake/, error.message)
    assert_match(%r{`first_wake_at:` of 401 / 100r or less}, error.message)
  end

  # Ten minutes on, a timer whose period is worked out each wake and never re-armed from where the
  # interrupt got to is still on the interpreter's wakes.
  def test_after_ten_minutes_the_wakes_are_where_they_were
    built = game(asked_on: [35_800], wakes: WAKES)
    heard = heard_on_cartridge(built, 35_830)
    wanted = heard_on_interpreter(built, 35_830)

    assert_equal 1, heard.size
    assert_operator heard.first.first, :>=, wanted.first.first, "never before its wake"
    assert_operator heard.first.first, :<=, wanted.first.first + 1
  end
end
