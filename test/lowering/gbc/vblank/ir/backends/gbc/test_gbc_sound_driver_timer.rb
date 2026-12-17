# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A game on its sound driver's timer, played by a Color cartridge's sound program in its timer
# interrupt and held to the interpreter's sound, pass by pass (GBC::CheckedRun).
class TestGBCSoundDriverTimer < Minitest::Test
  Game = SoundMomentsGame

  private def assert_plays_as_the_interpreter(frames: 90, **settings)
    program = Game.program(console: :gbc, **settings)
    VBlank::IR::Backends::GBC::CheckedRun.new.run(program, frames: frames) # raises where the two part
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

  def test_the_music_volume_turned_down_while_the_song_plays
    assert_plays_as_the_interpreter(song_on: { 1 => nil }, silent_on: 25)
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

  # A row is a moment inside the pass's first frame, so a wake before the pass ends hears the
  # request where the wake's own moment is after the row.
  def test_requests_sent_at_screen_rows
    assert_plays_as_the_interpreter(song_on: { 1 => 20 }, chime_on: { 12 => 30, 30 => 100, 48 => 5, 61 => 140 },
                                    bell_on: { 30 => 40, 61 => nil, 75 => 90 }, frames: 110)
  end

  # NR44, whose top bit starts a note on the noise voice, and TAC, which the runtime writes once to
  # start its timer as the first frame is shown.
  NR44 = 0xFF23
  TAC = 0xFF07
  # NR42, the noise voice's volume: the runtime quiets the voice by starting it at volume nought.
  NR42 = 0xFF21

  # The most a note on the console may come after its wake's moment, in dots of the screen's clock:
  # a count of the timer, and the interrupt's own work up to the note, which is under seven screen
  # lines in mGBA.
  MOST_DOTS_AFTER_WAKE = 512 + (7 * 456)

  private def with_color_core(program)
    VBlank::Diagnostics::Emulator.load!
    cartridge = VBlank::IR::Backends::GBC.new.build(program)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      File.binwrite(path, cartridge.bytes)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      yield core, cartridge
    ensure
      core&.destroy
    end
  end

  # The processor's cycles to a dot of the screen's clock, from the clock after each frame.
  private def cycles_a_dot(clocks)
    (clocks.last - clocks[-11]).fdiv(10 * VBlank::Console::COLOR.cycles_a_frame).round
  end

  # The moments +program+'s cartridge starts a note on the noise voice, in dots from the start of
  # pass 0 as the interpreter counts them: the timer is started as frame 1 is shown.
  private def noise_note_moments(program, frames)
    with_color_core(program) do |core, _cartridge|
      core.watch(TAC)
      core.watch(NR42, true)
      core.watch(NR44, true)
      changes = []
      clocks = Array.new(frames) do
        core.run_frame
        changes.concat(core.take_changes)
        core.global_time
      end
      # The last start: a game counting the frames its screen is off for has the timer before.
      started = changes.reverse.find { |change| change[:address] == TAC && change[:now].anybits?(0x04) }
      scale = cycles_a_dot(clocks)
      keys = sounding_key_ons(changes).select { |change| change[:cycle] > started[:cycle] }
      keys.map { |change| VBlank::Console::COLOR.cycles_a_frame + ((change[:cycle] - started[:cycle]) / scale) }
    end
  end

  # The writes among +changes+ that start a note with some volume to it.
  private def sounding_key_ons(changes)
    volume = 0
    changes.select do |change|
      volume = change[:now] >> 4 if change[:address] == NR42
      change[:address] == NR44 && volume.positive?
    end
  end

  # Every note +program+ sounds on the noise voice in +frames+ frames is keyed by its cartridge
  # once, none before its wake's moment and none later than the latency after it.
  private def assert_notes_keyed_on_their_wakes(program, frames, at_least:)
    interpreter = Reference.new.run(program, frames: frames)
    wakes = interpreter.timed_audio.select { |timed| timed.entry[0] == :note && timed.entry[2].positive? }.map(&:moment)
    keyed = noise_note_moments(program, frames + 5)

    assert_operator wakes.length, :>=, at_least
    after = keyed.zip(wakes).take(keyed.length).filter_map { |moment, wake| (moment - wake).to_f.round if wake }
    early = after.index(&:negative?)

    assert_nil early, -> { "note #{early} was keyed #{-after[early]} dots before its wake" }
    late = after.index { |dots| dots > MOST_DOTS_AFTER_WAKE }

    assert_nil late, -> { "note #{late} of #{after.length} was keyed #{after[late]} dots after its wake (the first came #{after.first} after; least in each tenth #{after.each_slice(after.length / 10 + 1).map(&:min)})" }
    heard = keyed.count { |moment| moment <= wakes.last + MOST_DOTS_AFTER_WAKE }

    assert_equal wakes.length, heard, "a key-on for each note"
  end

  def test_each_note_is_keyed_between_its_wake_and_the_wake_plus_the_latency
    asks = { 12 => nil, 30 => nil, 47 => nil, 66 => nil, 83 => nil }
    assert_notes_keyed_on_their_wakes(Game.program(console: :gbc, chime_on: asks), 130, at_least: 10)
  end

  private def chiming_game
    chime = Game.chime
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      sfx = sound_effects :sfx, { chime: chime }
      count = var(:count, 0)
      game_loop do
        sfx.play :chime if count & 31 == 12
        count = count + 1
        wait_vblank
      end
    end
  end

  # The timer is set again at every wake, and a count of it lost there is never made up, so a
  # fault of one count in many wakes shows only in a long game.
  LONG_GAME_FRAMES = 36000

  def test_wakes_stay_on_their_moments_in_a_long_game
    assert_notes_keyed_on_their_wakes(program_of(&chiming_game), LONG_GAME_FRAMES, at_least: LONG_GAME_FRAMES / 20)
  end

  # A game with bent rows, so the display's interrupt is let in while a wake runs, playing a note of
  # noise on every tick of its song on a fast timer. Each pass is +turns+ of work and more, a
  # different amount for each of sixty-four passes, so passes several frames long end at every part
  # of a frame: some just before a blank, which the game then sleeps through with its wakes waiting
  # for it, a frame's worth of them.
  private def long_passes_declaration(turns)
    score = VBlank::Audio::Score
    notes = ->(key) { (0...32).map { |at| score::Note.new(at: at, key: key, length: 1) } }
    tune = score.new(tempo: 240, ticks_per_beat: 48, length: 32,
                     parts: [score::Part.new(notes: notes.(:C4)), score::Part.new(notes: notes.(:E4)),
                             score::Part.new(plays: :wave, notes: notes.(:G3)), score::Part.new(plays: :noise, notes: notes.(:A5))])
    VBlank.game("LONG PASSES", consoles: %i[gbc]) do
      screen :tiled
      image :bar, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      enable_sound
      sound_driver interrupts_per_second: TestGBCSoundDriverTimer::FAST_WAKES
      music = songs :music, [tune]
      music.play 0
      water.scroll_each_row { |row| row & 7 }
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        count = count + 1
        repeat(((count & 63) * (turns / 32)) + turns) { busy = busy + 1 } if turns.positive?
      end
    end
  end

  # How many blanks +program+'s cartridge has counted after +frames+ frames of the emulator's.
  private def blanks_counted(program, frames)
    with_color_core(program) do |core, cartridge|
      frames.times { core.run_frame }
      place = cartridge.built.runtime[VBlank::IR::Backends::GBC::Runtime::Frame::FRAMES]
      core.bus_read8(place) | (core.bus_read8(place + 1) << 8)
    end
  end

  FAST_WAKES = 450
  LONG_PASSES_FRAMES = 2400
  LONG_PASS_TURNS = 640

  # Waiting wakes are late by design, up to a frame and more. A count of the timer lost while they
  # are played is late for good, so what is held is the least any note of the last stretch comes
  # after its wake.
  def test_wakes_stay_on_their_moments_after_passes_of_several_frames
    game = long_passes_declaration(LONG_PASS_TURNS)
    quiet = long_passes_declaration(0).program(console: :gbc)

    assert_in_delta blanks_counted(quiet, LONG_PASSES_FRAMES), blanks_counted(game.program(console: :gbc), LONG_PASSES_FRAMES),
                    2, "every blank is counted"

    interpreter = Reference.new.run(quiet, frames: LONG_PASSES_FRAMES)
    wakes = interpreter.timed_audio.select { |timed| timed.entry[0] == :note && timed.entry[2].positive? }.map(&:moment).uniq
    keyed = noise_note_moments(game.program(console: :gbc), LONG_PASSES_FRAMES)
    after = keyed.zip(wakes).filter_map { |moment, wake| (moment - wake).to_f.round if wake }

    assert_operator after.length, :>=, LONG_PASSES_FRAMES, "#{wakes.length} notes, #{keyed.length} keyed, least in each tenth #{after.each_slice((after.length / 10) + 1).map(&:min)}"
    assert_nil after.index(&:negative?), "no note before its wake"
    assert_operator after.last(after.length / 10).min, :<=, MOST_DOTS_AFTER_WAKE
  end

  # A game whose blank copies are as heavy as the build lets a pass a frame long be, beside music
  # on the sound driver's timer. Every pass it:
  # * gives +HEAVY_CELLS+ background cells the other of two tiles, which the blank writes
  #   (Runtime::Picture, rt_picture_cells),
  # * moves all forty sprites the console's sprite table holds (Pan Docs, "OAM": 40 entries), and
  # * changes a tint, so the colours are copied.
  # Measured with this driver's tune on the Color: up to 28 cells keep a pass to a frame, and 32
  # take more than one (183 passes in 200 frames), which is a game running slower than the
  # interpreter's answer and not a copy that is long, so 28 is as heavy as the copies get here.
  HEAVY_CELLS = 28
  HEAVY_SPRITES = 40
  HEAVY_FRAMES = 200

  private def heavy_copies_game
    score = VBlank::Audio::Score
    notes = ->(key) { (0...32).map { |at| score::Note.new(at: at, key: key, length: 1) } }
    tune = score.new(tempo: 125, ticks_per_beat: 24, length: 32,
                     parts: [score::Part.new(notes: notes.(:C4)), score::Part.new(notes: notes.(:E4)),
                             score::Part.new(plays: :wave, notes: notes.(:G3)), score::Part.new(plays: :noise, notes: notes.(:A5))])
    cells = HEAVY_CELLS
    sprites = HEAVY_SPRITES
    VBlank.game("HEAVY COPIES", consoles: %i[gbc]) do
      screen :tiled
      image(:dark, "#" => :blue, "." => :black) { (["##..##.."] * 8).join("\n") }
      image(:light, "#" => :yellow, "." => :red) { (["#..##..#"] * 8).join("\n") }
      image(:ball, "#" => :white) { Minitest::Test::SOLID_TILE }
      tiles :set, "a" => :dark, "b" => :light
      world = background :world, tiles: :set, map: Array.new(32) { "a" * 32 }
      balls = Array.new(sprites) { |n| sprite :ball, at: [(n % 20) * 8, (n / 20) * 8] }
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      music = songs :music, [tune]
      music.play 0
      phase = var :phase, 0
      count = var :count, 0
      game_loop do
        cells.times { |n| world.set_tile n % 20, n / 20, phase }
        balls.each { |ball| ball.x = (count + ball.x) & 127 }
        tint :blue, (count & 7) * 10
        phase = 1 - phase
        count = count + 1
      end
    end
  end

  # The dots of the screen's clock in one line, and the lines of a blank, from Pan Docs ("LCD
  # Status Registers", "STAT modes"): a line is 456 dots and the vertical blank is the ten lines
  # after the 144 drawn, which is where video memory is open and where the build keeps its copies:
  # the cells it cannot write in one wait for the blank after (test_gbc_cells_per_blank.rb).
  DOTS_A_LINE = 456
  BLANK_LINES = 10

  # How many lines before the blank a wake is held for the copies. Written here and not read from
  # the runtime, so a runtime that holds longer is late by this test's measure.
  LINES_HELD_BEFORE_BLANK = 10

  # The most a note may come after its wake's moment in a game that copies in the blank. A wake
  # that comes due in the lines before the blank, or in it, waits for the copies
  # (rt_timer_run_held_for_blank), and one after the pass's last blank waits for the next pass
  # (rt_timer_run_waiting), which starts as the copies end. So it comes up to the lines held
  # before the blank and the blank itself late, then the interrupt's work to the note.
  MOST_DOTS_AFTER_WAKE_WITH_COPIES =
    MOST_DOTS_AFTER_WAKE +
    ((LINES_HELD_BEFORE_BLANK + BLANK_LINES) * DOTS_A_LINE)

  # How late each note is keyed in +program+ over +frames+ frames, in dots, in note order.
  private def dots_after_wakes(program, frames)
    interpreter = Reference.new.run(program, frames: frames)
    wakes = interpreter.timed_audio.select { |timed| timed.entry[0] == :note && timed.entry[2].positive? }.map(&:moment).uniq
    keyed = noise_note_moments(program, frames + 5)
    keyed.zip(wakes).filter_map { |moment, wake| (moment - wake).to_f.round if wake }
  end

  def test_notes_are_keyed_within_the_copies_of_their_wakes_in_a_game_with_heavy_copies
    game = heavy_copies_game
    after = dots_after_wakes(game.program(console: :gbc), HEAVY_FRAMES)
    reader = VBlank::Diagnostics::Verifier.new(game.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false), frames: HEAVY_FRAMES)
    passes = reader.var(:count)
    reader.close

    assert_operator passes, :>=, HEAVY_FRAMES - 5, "a pass a frame, so the passes are where the interpreter has them"
    assert_operator after.length, :>=, 150, "a key-on for each note"
    assert_nil after.index(&:negative?), "no note before its wake"
    # The copies do delay notes past the plain latency. Were none late, the test would not see a
    # wake held for the blank, and it would pass on a build that held none.
    assert_operator after.max, :>, MOST_DOTS_AFTER_WAKE, "some wake waited for the copies"
    late = after.index { |dots| dots > MOST_DOTS_AFTER_WAKE_WITH_COPIES }

    assert_nil late, -> { "note #{late} of #{after.length} was keyed #{after[late]} dots after its wake, over #{MOST_DOTS_AFTER_WAKE_WITH_COPIES}" }
  end

  # The nearest wrong bound: the lines held before the blank, with none for the blank, is passed
  # by the same game, so the copies' delay is what the bound above allows for.
  def test_the_bound_without_the_blank_is_passed_by_the_heavy_game
    after = dots_after_wakes(heavy_copies_game.program(console: :gbc), HEAVY_FRAMES)
    without_blank = MOST_DOTS_AFTER_WAKE +
                    (LINES_HELD_BEFORE_BLANK * DOTS_A_LINE)

    assert_operator after.max, :>, without_blank
  end

  private def plain_game
    chime = Game.chime
    proc do
      enable_sound
      sfx = sound_effects :sfx, { chime: chime }
      count = var(:count, 0)
      game_loop do
        sfx.play :chime if count % 20 == 12
        count = count + 1
        wait_vblank
      end
    end
  end

  # A game that names no timer keeps the blank as its sound program's clock: each note is keyed in
  # the vertical blank, which is ten screen lines long.
  def test_a_game_naming_no_timer_keys_its_notes_in_the_blank
    with_color_core(program_of(&plain_game)) do |core, _cartridge|
      core.watch(NR44, true)
      keys = []
      blanks = Array.new(130) do
        core.run_frame
        keys.concat(core.take_changes.map { |change| change[:cycle] })
        core.global_time
      end
      scale = cycles_a_dot(blanks)
      settled = keys.select { |cycle| cycle > blanks[10] }
      after = settled.map { |cycle| (cycle - blanks.reverse.find { |blank| blank <= cycle }) / scale }

      assert_operator after.length, :>=, 8, "the chimes of six rounds of passes"
      after.each { |dots| assert_operator dots, :<=, 10 * 456 }
    end
  end

  # A tune of three voices, a note on every tick of each, for what a wake costs.
  private def three_voice_tune
    score = VBlank::Audio::Score
    notes = ->(key) { (0...8).map { |at| score::Note.new(at: at, key: key, length: 1) } }
    score.new(tempo: 125, length: 8, parts: [score::Part.new(notes: notes.(:C4)), score::Part.new(notes: notes.(:E4)),
                                             score::Part.new(plays: :noise, notes: notes.(:A5))])
  end

  private def game_playing_three_voices(timer:)
    tune = three_voice_tune
    program_of do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES if timer
      music = songs :music, [tune]
      music.play 0
      game_loop { wait_vblank }
    end
  end

  SOUND_ROUTINES = /\Art_(timer|music|sfx|swell|wobble|shape)/

  # The processor's cycles spent in the sound program's routines over +frames+ frames of
  # +program+'s cartridge, once its song is going.
  private def sound_cycles(program, frames)
    with_color_core(program) do |core, cartridge|
      fixed = cartridge.built.code.select { |_label, place| place.address < 0x4000 }
      starts = fixed.map { |label, place| [label, place.address] }.sort_by(&:last)
      30.times { core.run_frame }
      core.profile_gb(frames)[:spent].sum do |key, cycles|
        address = key & 0xFFFF
        next 0 unless address < 0x4000

        at = starts.bsearch_index { |_label, start| start > address } || starts.length
        at.positive? && starts[at - 1].first.to_s.match?(SOUND_ROUTINES) ? cycles : 0
      end
    end
  end

  # What a wake of the driver's timer costs beside what a frame of the same song costs played from
  # the blank, which is where the console's own games most often ran their sound engines: once a
  # frame in the VBlank interrupt (pret's pokered, home/vblank.asm, calls Audio1_UpdateMusic there).
  # A wake does the frame's work and besides it counts the tempos, looks for requests and sets the
  # timer for the next wake. The budget is that fixed work: a wake costs no more than a frame of the
  # blank player and half as much again.
  def test_a_wake_costs_no_more_than_half_as_much_again_as_a_frame_of_the_same_song_from_the_blank
    frames = 240
    console = VBlank::Console::COLOR
    wakes = frames * console.cycles_a_frame * Game::WAKES / console.cycles_a_second
    a_wake = sound_cycles(game_playing_three_voices(timer: true), frames) / wakes.to_f
    a_frame = sound_cycles(game_playing_three_voices(timer: false), frames) / frames.to_f

    assert_operator a_frame, :>, 0
    assert_operator a_wake, :<=, MOST_FRAMES_A_WAKE * a_frame, "a wake #{a_wake.round}, a frame #{a_frame.round}"
  end

  MOST_FRAMES_A_WAKE = 1.5

  # Twenty effects asked for on one pass, and a song named after them.
  private def crowded_game
    chime = Game.chime
    tune = Game.tune
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      sfx = sound_effects :sfx, { chime: chime, bell: chime }
      music = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        if count == 10
          sfx.play :chime
          sfx.play :bell
          sfx.play :chime
          sfx.play :bell
          sfx.play :chime
          sfx.play :bell
          sfx.play :chime
          sfx.play :bell
          sfx.play :chime
          sfx.play :bell
          sfx.play :chime
          sfx.play :bell
          sfx.play :chime
          sfx.play :bell
          sfx.play :chime
          sfx.play :bell
          sfx.play :chime
          sfx.play :bell
          sfx.play :chime
          sfx.play :bell
          music.play 0
        end
        count = count + 1
        wait_vblank
      end
    end
  end

  def test_every_request_of_a_crowded_pass_is_heard
    VBlank::IR::Backends::GBC::CheckedRun.new.run(program_of(&crowded_game), frames: 70)
  end

  # More effects asked for on one pass than the list has room for, in a loop whose turns the build
  # cannot count, and a song named on that pass and every one after.
  private def overfull_game
    chime = Game.chime
    tune = Game.tune
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      sfx = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      count = var(:count, 0)
      turns = var(:turns, 300)
      game_loop do
        if count == 10
          repeat(turns) { sfx.play :chime }
        end
        music.play 0 if count >= 10
        count = count + 1
        wait_vblank
      end
    end
  end

  # NR12, the first square voice's volume, which the tune's notes write.
  NR12 = 0xFF12

  def test_a_song_named_while_the_list_is_full_plays_once_there_is_room
    with_color_core(program_of(&overfull_game)) do |core, _cartridge|
      30.times { core.run_frame }
      core.watch(NR12, true)
      writes = []
      120.times do
        core.run_frame
        writes.concat(core.take_changes)
      end

      assert(writes.any? { |write| (write[:now] >> 4).positive? }, "the tune's notes are sounded")
    end
  end

  # The same for the music volume, which the runtime sends only where it has moved.
  private def overfull_volume_game
    chime = Game.chime
    tune = Game.tune
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      sfx = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      count = var(:count, 0)
      turns = var(:turns, 300)
      game_loop do
        music.play 0 if count == 2
        if count == 60
          repeat(turns) { sfx.play :chime }
          music_volume 0
        end
        count = count + 1
        wait_vblank
      end
    end
  end

  def test_a_music_volume_set_while_the_list_is_full_is_heard_once_there_is_room
    with_color_core(program_of(&overfull_volume_game)) do |core, _cartridge|
      120.times { core.run_frame }
      core.watch(NR12, true)
      writes = []
      120.times do
        core.run_frame
        writes.concat(core.take_changes)
      end

      refute(writes.any? { |write| (write[:now] >> 4).positive? }, "the tune is silent at volume nought")
    end
  end

  private def program_of(&)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval(&)
    builder.finalize_program
    builder.program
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
        count = count + 1
        wait_vblank
      end
    end
  end

  private def frames_of_slow_pass(turns)
    cartridge = VBlank.build("SLOW", console: :gbc, out: nil, err: nil, &slow_game(turns))
    reader = VBlank::Diagnostics::Verifier.new(cartridge, frames: 0)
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

  def test_a_request_early_in_a_pass_of_several_frames_is_heard_from_the_blank_that_ends_it
    # The turns are measured here, so a quicker lowering makes the loop longer
    # and not the pass shorter.
    turns = [2000, 4000, 8000, 16_000, 32_000].find { |count| frames_of_slow_pass(count) >= 3 }

    refute_nil turns, "a pass of three frames or more"
    VBlank::IR::Backends::GBC::CheckedRun.new.run(program_of(&slow_game(turns)), frames: 40)
  end

  # Too many effects for each to have routines of its own: they play from rows in the cartridge's
  # banks (Runtime::EffectTable), some asked for while they still sound.
  TABLE_EFFECTS = 40
  TABLE_KEYS = %i[C5 E5 G5 B5].freeze

  private def table_game
    score = VBlank::Audio::Score
    effects = Array.new(TABLE_EFFECTS) do |n|
      notes = (0...12).map { |k| score::Note.new(at: k * 2, key: TABLE_KEYS[(n + k) % TABLE_KEYS.size], length: 1) }
      [:"e#{n}", score.new(tempo: 125, ticks_per_beat: 24, length: 24, plays_once: true, parts: [score::Part.new(notes: notes)])]
    end.to_h
    total = TABLE_EFFECTS
    proc do
      enable_sound
      sound_driver interrupts_per_second: 100
      list = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        list.play count % total if count % 5 == 2
        list.play 0 if count % 7 == 3
        count = count + 1
      end
    end
  end

  # The list of what the game asks for between two wakes holds 128, so a loop that asks for more
  # in one pass would lose the rest without a word.
  private def asking_game(times, only_first: false)
    score = VBlank::Audio::Score
    effect = score.new(tempo: 125, ticks_per_beat: 24, length: 24, plays_once: true,
                       parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :C5, length: 2)])])
    if only_first
      proc do
        enable_sound
        sound_driver interrupts_per_second: 100
        sfx = sound_effects :sfx, { chime: effect }
        game_loop { repeat(times) { |n| sfx.play :chime if n == 0 } }
      end
    else
      proc do
        enable_sound
        sound_driver interrupts_per_second: 100
        sfx = sound_effects :sfx, { chime: effect }
        game_loop { repeat(times) { sfx.play :chime } }
      end
    end
  end

  def test_a_loop_asking_for_more_effects_than_the_list_holds_stops_the_build
    error = assert_raises(VBlank::BuildError) do
      VBlank.build("ASKS", console: :gbc, out: nil, err: nil, &asking_game(129))
    end

    assert_match(/129 sound effects in one pass/, error.message)
  end

  def test_a_loop_asking_for_as_many_effects_as_the_list_holds_builds
    assert VBlank.build("ASKS", console: :gbc, out: nil, err: nil, &asking_game(128))
  end

  def test_a_long_loop_asking_under_a_test_builds
    assert VBlank.build("ASKS", console: :gbc, out: nil, err: nil, &asking_game(200, only_first: true))
  end

  def test_a_long_loop_asking_and_leaving_early_builds
    score = VBlank::Audio::Score
    effect = score.new(tempo: 125, ticks_per_beat: 24, length: 24, plays_once: true,
                       parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :C5, length: 2)])])

    built = VBlank.build("ASKS", console: :gbc, out: nil, err: nil) do
      enable_sound
      sound_driver interrupts_per_second: 100
      sfx = sound_effects :sfx, { chime: effect }
      game_loop do
        200.times do |n|
          sfx.play :chime
          break if n == 3
        end
      end
    end

    assert built
  end

  def test_effects_kept_in_the_banks
    built = VBlank.build("TABLE", console: :gbc, out: nil, err: nil, &table_game)

    assert built.built.code.key?("rt_sfx_started"), "the effects are played from their rows"
    VBlank::IR::Backends::GBC::CheckedRun.new.run(program_of(&table_game), frames: 160)
  end

  # What the game asks for `this_frame: true` is played where it asks, with what it asked for
  # before it.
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
        count = count + 1
        wait_vblank
      end
    end
  end

  def test_requests_played_where_they_are_asked_and_a_tune_held
    VBlank::IR::Backends::GBC::CheckedRun.new.run(program_of(&this_frame_game), frames: 90)
  end

  # A game that reads how long the console has been on has its timer count the frames the screen is
  # off for, and hand it to the sound program as the screen comes on. +turns+ of work while setting
  # up make those frames several.
  private def power_on_game(turns)
    chime = Game.chime
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      sfx = sound_effects :sfx, { chime: chime }
      busy = var(:busy, 0)
      repeat(turns) { busy += 1 }
      count = var(:count, 0)
      first = var(:first, 0)
      game_loop do
        first = frames_since_power_on if count == 0
        sfx.play :chime if count & 31 == 12
        count = count + 1
        wait_vblank
      end
    end
  end

  SETTING_UP_TURNS = 20_000

  def test_a_game_reading_the_frames_since_power_on_plays_on_the_timer
    cartridge = VBlank.build("POWER", console: :gbc, out: nil, err: nil, &power_on_game(SETTING_UP_TURNS))
    reader = VBlank::Diagnostics::Verifier.new(cartridge, frames: 120)
    first = reader.var(:first)
    passes = reader.var(:count)

    assert_operator first, :>=, 3, "setting up took frames, and they are counted"
    assert_operator passes, :>=, 120 - first - 10, "a pass a frame once the screen is on"
  ensure
    reader&.close
  end

  def test_notes_are_keyed_on_their_wakes_in_a_game_reading_the_frames_since_power_on
    assert_notes_keyed_on_their_wakes(program_of(&power_on_game(0)), 200, at_least: 10)
  end

  def test_a_second_song_taken_up_from_the_list
    second = Game.tune(ticks_per_beat: 12)
    assert_plays_as_the_interpreter(song_on: { 1 => nil }, second_tune: second, switch_on: 40)
  end
end
