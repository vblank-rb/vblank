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
      core.watch(NR44, true)
      changes = []
      clocks = Array.new(frames) do
        core.run_frame
        changes.concat(core.take_changes)
        core.global_time
      end
      started = changes.find { |change| change[:address] == TAC && change[:now].anybits?(0x04) }
      scale = cycles_a_dot(clocks)
      keys = changes.select { |change| change[:address] == NR44 && change[:cycle] > started[:cycle] }
      keys.map { |change| VBlank::Console::COLOR.cycles_a_frame + ((change[:cycle] - started[:cycle]) / scale) }
    end
  end

  def test_each_note_is_keyed_between_its_wake_and_the_wake_plus_the_latency
    asks = { 12 => nil, 30 => nil, 47 => nil, 66 => nil, 83 => nil }
    interpreter = Reference.new.run(Game.program(console: :gbc, chime_on: asks), frames: 130)
    wakes = interpreter.timed_audio.select { |timed| timed.entry[0] == :note && timed.entry[2].positive? }.map(&:moment)
    keyed = noise_note_moments(Game.program(console: :gbc, chime_on: asks), 135)

    assert_equal 10, wakes.length, "five chimes of two notes"
    wakes.each do |wake|
      dots = keyed.map { |moment| moment - wake }.select { |after| after >= 0 }.min

      assert dots && dots <= MOST_DOTS_AFTER_WAKE, "the note due at #{wake.to_f.round} came #{dots.inspect} dots after"
    end
  end

  private def plain_game
    chime = Game.chime
    proc do
      enable_sound
      sfx = sound_effects :sfx, { chime: chime }
      count = var(:count, 0)
      game_loop do
        sfx.play :chime if count % 20 == 12
        count.store! count + 1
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

  private def program_of(&)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval(&)
    builder.finalize_program
    builder.program
  end

  # The effect asked for on the game's sixth pass, before a loop that makes the pass take three
  # frames or more.
  SLOW_PASS = 5
  SLOW_TURNS = 4000

  private def slow_game
    chime = Game.chime
    pass_asked = SLOW_PASS
    turns = SLOW_TURNS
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

  private def frames_of_slow_pass
    cartridge = VBlank.build("SLOW", console: :gbc, out: nil, err: nil, &slow_game)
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
    assert_operator frames_of_slow_pass, :>=, 3, "the pass takes three frames or more"
    VBlank::IR::Backends::GBC::CheckedRun.new.run(program_of(&slow_game), frames: 40)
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
        count.store! count + 1
      end
    end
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
        count.store! count + 1
        wait_vblank
      end
    end
  end

  def test_requests_played_where_they_are_asked_and_a_tune_held
    VBlank::IR::Backends::GBC::CheckedRun.new.run(program_of(&this_frame_game), frames: 90)
  end

  def test_a_second_song_taken_up_from_the_list
    second = Game.tune(ticks_per_beat: 12)
    assert_plays_as_the_interpreter(song_on: { 1 => nil }, second_tune: second, switch_on: 40)
  end
end
