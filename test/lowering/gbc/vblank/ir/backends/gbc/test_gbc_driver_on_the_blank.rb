# frozen_string_literal: true

require "test_helper"

# A sound driver that wakes once a frame is woken by the blank (IR::SoundTimeline#driver_on_blank?),
# so its cartridge holds no timer's routines, and the checked run holds it to the interpreter.
class TestGBCDriverOnTheBlank < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  Score = VBlank::Audio::Score

  CONSOLE = VBlank::Console.described(:gbc)
  RATE = Rational(CONSOLE.cycles_a_second, CONSOLE.cycles_a_frame)

  # The routines that arm a timer, count to a wake's place and stamp a pass again.
  TIMER_ROUTINES = %w[rt_timer_start_unless_on rt_timer_alarm rt_timer_arm rt_timer_next rt_timer_restamp
                      rt_timer_run_waiting rt_timer_run_held_for_blank].freeze

  private def score(notes, tempo: RATE, **settings) = Score.new(tempo: tempo, ticks_per_beat: 60, parts: [Score::Part.new(notes: notes)], **settings)

  private def tune(tempo)
    notes = %i[C4 E4 G4 C5].each_with_index.map { |key, at| Score::Note.new(at: at * 4, key: key, length: 3) }
    score(notes, tempo: tempo, length: 16)
  end

  private def chime = score([Score::Note.new(at: 0, key: :A5, length: 5)], plays_once: true)

  # A song, a chime, a pass of several frames and a row the display's interrupt bends, so the
  # blank's wake runs both in the wait and in the middle of a pass, with a bent row due while it
  # does.
  private def game(tempo: RATE)
    music = [tune(tempo)]
    hit = chime
    VBlank.game("ON THE BLANK", consoles: %i[gbc]) do
      screen :tiled
      image :bar, "." => :black, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      sound_driver interrupts_per_second: RATE
      enable_sound
      tunes = songs :music, music
      effects = sound_effects :sfx, { chime: hit }
      passes = var :passes, 0
      busy = var :busy, 0
      water.scroll_each_row { |row| row & 7 }
      game_loop do
        tunes.play 0 if passes == 2
        effects.play :chime if passes == 9
        effects.play :chime if passes == 21
        repeat(3000) { busy = busy + 1 } if passes == 20
        stop_music if passes == 34
        passes = passes + 1
      end
    end.program(console: :gbc)
  end

  def test_the_cartridge_holds_no_timer_and_keeps_to_the_interpreter
    rom = GBC::CheckedRun.new.build(game)

    assert_empty TIMER_ROUTINES.select { |name| rom.built.code.key?(name) }
    assert rom.built.code.key?("rt_timer_wake"), "the driver's own wake"

    run = GBC::CheckedRun.new
    run.run(game, frames: 60) # raises where the cartridge and the interpreter part
    assert_includes run.sound_arrivals.map(&:kind), :wake
  end

  def test_a_game_whose_tempos_all_tick_once_a_wake_counts_nothing
    refute GBC::CheckedRun.new.build(game).built.code.key?("rt_timer_step_counts")
  end

  def test_a_game_with_another_tempo_counts_on_the_blank_and_keeps_to_the_interpreter
    rom = GBC::CheckedRun.new.build(game(tempo: 150))

    assert_empty TIMER_ROUTINES.select { |name| rom.built.code.key?(name) }
    assert rom.built.code.key?("rt_timer_step_counts"), "the counts of the tempos"

    run = GBC::CheckedRun.new
    run.run(game(tempo: 150), frames: 200) # raises where the cartridge and the interpreter part
    assert_includes run.sound_arrivals.map(&:kind), :wake
  end

  # Effects kept in the banks and played from rows (Runtime::EffectTable), which move on only on a
  # wake that ticks the effects: forty of them, at 50 ticks a second on the blank's 59.7 wakes. The
  # game names
  # a count (`tick_count_at_song_start: 0`, with no song to set it): a rate alone lays effects on
  # the wakes.
  TABLE_EFFECTS = 40
  TABLE_KEYS = %i[C5 E5 G5 B5].freeze

  private def table_game
    effects = Array.new(TABLE_EFFECTS) do |n|
      notes = (0...12).map { |k| Score::Note.new(at: k * 2, key: TABLE_KEYS[(n + k) % TABLE_KEYS.size], length: 1) }
      [:"e#{n}", Score.new(tempo: 125, ticks_per_beat: 24, length: 24, plays_once: true, parts: [Score::Part.new(notes: notes)])]
    end.to_h
    proc do
      enable_sound
      sound_driver interrupts_per_second: RATE, tick_count_at_song_start: 0
      list = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        list.play count % TABLE_EFFECTS if count % 5 == 2
        list.play 0 if count % 7 == 3
        count = count + 1
      end
    end
  end

  def test_effects_kept_in_the_banks_move_on_at_the_counted_ticks
    code = table_game
    built = VBlank.build("TABLE", console: :gbc, out: nil, err: nil, &code)
    builder = VBlank::Builder.new
    builder.instance_eval(&code)
    builder.finalize_program
    program = builder.program.copy.tap { |copy| copy.console = :gbc }

    assert built.built.code.key?("rt_sfx_started"), "the effects are played from their rows"
    assert built.built.code.key?("rt_timer_step_counts"), "the counts of the tempos"
    GBC::CheckedRun.new.run(program, frames: 200) # raises where the two part
  end

  def test_a_loop_asking_for_more_effects_than_the_driver_keeps_is_refused_without_naming_a_timer
    effect = chime
    error = assert_raises(VBlank::BuildError) do
      VBlank.build("ASKS", console: :gbc, out: nil, err: nil) do
        enable_sound
        sound_driver interrupts_per_second: RATE
        sfx = sound_effects :sfx, { chime: effect }
        game_loop { repeat(129) { sfx.play :chime } }
      end
    end

    assert_match(/129 sound effects in one pass/, error.message)
    assert_match(/the sound driver keeps 128/, error.message)
    refute_match(/timer/, error.message)
  end
end
