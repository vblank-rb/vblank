# frozen_string_literal: true

require "test_helper"
require "stringio"

# A plain `sound_driver` puts the game's sound on the console's own sound timer, at the rate the
# console's description gives (Console::Description#sound_timer_rate). A game names no rate unless
# it is a port matching an original's driver, and a rate it names still wins.
class TestSoundDriverDefaultRate < Minitest::Test
  # Each console's default, written out whole so a change to the description shows here.
  DEFAULTS = {
    gba: Rational(16_777_216, 140_448),       # twice a frame: a wake walks one 60-a-second tick at most
    gbc: Rational(4_194_304, 35_112),         # twice a frame
    snes: Rational(8000, 64),                 # 125 a second: timer 0 at a divisor of 64
    genesis: Rational(53_693_175, 448_020),   # twice a frame
    ps1: Rational(33_868_800, 566_122),       # once a frame, as games on libsnd's SS_TICK60 wake
    dos: Rational(140)                        # 140 a second: id's PIT rate for Keen Dreams music
  }.freeze

  # The wakes a second of the sound timer a game on +console+ gets from `sound_driver(**settings)`.
  private def wakes_of(console, **settings)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    builder.instance_eval do
      sound_driver(**settings)
      sound_effects :sfx, { chime: VBlank::Audio::Score.new(plays_once: true, parts: [VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :A5)])]) }
    end
    builder.finalize_program
    VBlank::IR::SoundTimeline.of(builder.program).wakes_a_second
  end

  DEFAULTS.each do |console, rate|
    define_method(:"test_a_plain_sound_driver_wakes_on_the_#{console}_default_rate") do
      assert_equal rate, wakes_of(console)
    end
  end

  def test_a_driver_setting_without_a_rate_keeps_the_default_rate
    assert_equal DEFAULTS.fetch(:snes), wakes_of(:snes, effects_start: :on_next_tick)
  end

  # A Score ticks 60 times a second. A default that wakes less often can keep its time only on a
  # console whose wake walks every tick that is due (Console::Description#sound_walks_every_due_tick),
  # as the PlayStation's, at once a frame.
  DEFAULTS.each do |console, rate|
    define_method(:"test_the_#{console}_default_keeps_a_scores_time") do
      assert keeps_score_time?(VBlank::Console.described(console), rate)
    end
  end

  def test_a_wake_a_frame_cannot_keep_a_scores_time_where_a_wake_walks_one_tick
    one_tick = VBlank::Console.described(:ps1).with(sound_walks_every_due_tick: false)

    refute keeps_score_time?(one_tick, DEFAULTS.fetch(:ps1))
  end

  # A plain `sound_driver` and a song, with no rate written, builds for each console that can name
  # it, alone or beside the Advance: the rate the framework picks is one its own build takes.
  CONSOLE_LISTS = [%i[gba], %i[gbc], %i[snes], %i[gba snes], %i[genesis], %i[ps1], %i[dos]].freeze
  CONSOLE_LISTS.each do |consoles|
    define_method(:"test_a_plain_sound_driver_with_a_song_builds_for_#{consoles.join('_and_')}") do
      assert_equal "", said_by_build(consoles)
    end
  end

  # A `song` block counts in sixtieths of a second, so a sixteenth at 240 beats a minute is four
  # of them: fifteen notes a second, the two keys in turn as the song comes round. A frame is
  # about a sixtieth, or a seventieth on DOS, so a note is four or five frames.
  def test_a_plain_sound_drivers_song_plays_at_its_written_speed
    player = game_player
    started = []
    logged = 0
    player.input_each_frame do |frame|
      player.audio.drop(logged).each { |entry| started << [frame, entry.last] if entry.first == :note }
      logged = player.audio.size
      []
    end
    program = plain_song_game.program(console: VBlank::Testing.console)
    player.run(program, frames: 120)

    gaps = started.each_cons(2).map { |one, other| other.first - one.first }
    assert_equal %w[C4 E4].map { |key| VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(key.to_sym) }.cycle.first(started.size),
                 started.map(&:last)
    assert_operator gaps.min, :>=, 3, "a note came early"
    assert_operator gaps.max, :<=, 5, "a note came late"
    notes_due = 120 * program.described_console.frame_seconds * 15
    assert_in_delta notes_due, started.size, 1, "notes in 120 frames"
  end

  private def plain_song_game(consoles = %i[gba gbc snes genesis ps1 dos])
    VBlank.game("PLAINSONG", consoles: consoles) do
      screen :bitmap
      sound_driver
      song(:tune) do
        tempo 240
        note :C4, :sixteenth
        note :E4, :sixteenth
      end
      play_song :tune
      passes = 0
      game_loop { passes += 1 }
    end
  end

  # What the build for the last of +consoles+ warns of, having built.
  private def said_by_build(consoles)
    err = StringIO.new
    plain_song_game(consoles).build_rom(console: consoles.last, out: StringIO.new, err: err)
    err.string
  end

  private def keeps_score_time?(console, wakes_a_second)
    wakes_a_second >= VBlank::Audio::Score::FRAME_RATE || console.sound_walks_every_due_tick
  end

  # A Super Nintendo wake walks one tick, so a game that names no rate, with a song or counted
  # effect that ticks faster than the console's own rate, takes the slowest timer that holds its
  # ticks: 8000 divided by the whole number under 8000 / ticks. Each score's tempo is in ticks a
  # second.
  FAST_SCORES = { 48 => Rational(8000, 64), 125 => Rational(8000, 64), 126 => Rational(8000, 63),
                  200 => Rational(8000, 40), 300 => Rational(8000, 26) }.freeze

  private def ticking(ticks, once: false)
    note = VBlank::Audio::Score::Note.new(at: 0, key: :A4)
    VBlank::Audio::Score.new(tempo: Rational(ticks * 60, 24), plays_once: once,
                             parts: [VBlank::Audio::Score::Part.new(notes: [note])])
  end

  private def fast_game(kind, ticks, consoles: %i[snes], driver: {})
    score = ticking(ticks, once: kind == :effect)
    VBlank.game("FASTTICKS", consoles: consoles) do
      screen :bitmap
      sound_driver(**driver)
      if kind == :effect
        sfx = sound_effects :sfx, { chime: score }
        game_loop { sfx.play :chime }
      else
        music = songs :music, { tune: score }
        music.play :tune
        game_loop {}
      end
    end
  end

  private def assert_snes_wakes(rate, kind, ticks, driver: {})
    program = fast_game(kind, ticks, driver: driver).program(console: :snes)

    assert_equal rate, VBlank::IR::SoundTimeline.of(program).wakes_a_second
    fast_game(kind, ticks, driver: driver).build_rom(console: :snes, out: StringIO.new, err: StringIO.new)
  end

  # An effect is laid out on the wakes and ticks once on each, so its own tempo asks for no
  # faster timer. A driver that keys effects on its count keeps their tempo, and does.
  FAST_SCORES.each_key do |ticks|
    define_method(:"test_a_song_of_#{ticks}_ticks_takes_a_timer_that_holds_them") do
      assert_snes_wakes FAST_SCORES.fetch(ticks), :song, ticks
    end

    define_method(:"test_an_effect_of_#{ticks}_ticks_laid_on_the_wakes_keeps_the_consoles_own_rate") do
      assert_snes_wakes DEFAULTS.fetch(:snes), :effect, ticks
    end

    define_method(:"test_a_counted_effect_of_#{ticks}_ticks_takes_a_timer_that_holds_them") do
      assert_snes_wakes FAST_SCORES.fetch(ticks), :effect, ticks, driver: { effects_start: :on_next_tick }
    end
  end

  def test_a_plain_sound_drivers_fast_score_plays_as_the_interpreter_plays_it
    game = fast_game(:song, 200, consoles: %i[gba gbc snes genesis ps1 dos])
    player = game_player
    player.run(game.program(console: VBlank::Testing.console), frames: 60)

    assert_operator player.audio.count { |entry| entry.first == :note }, :>, 0
  end

  def test_a_score_faster_than_the_fastest_timer_is_refused_with_the_tempo_to_lower
    err = StringIO.new
    assert_raises(VBlank::BuildError) do
      fast_game(:song, 500).build_rom(console: :snes, out: StringIO.new, err: err)
    end

    assert_match(/Lower the tempo/, err.string)
    refute_match(/Set `interrupts_per_second:`/, err.string)
  end

  def test_a_named_rate_overrides_the_default
    assert_equal Rational(8000, 96), wakes_of(:snes, interrupts_per_second: 8000 / 96r)
  end
end
