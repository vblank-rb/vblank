# frozen_string_literal: true

require "test_helper"

# A game that describes no `sound_driver` gets one with its first sound on a console whose
# description says so (Console::Description#sound_timer_by_default), unless it asks for
# `legacy_sound`. These build as such a console would, whether or not the run's console is one.
class TestLegacySound < Minitest::Test
  # The builder of a console that has the sound timer on by default.
  class TimerByDefault < VBlank::Builder
    def initialize(**)
      super
      @console = @console.with(sound_timer_by_default: true)
    end
  end

  # ...and of one that does not have it.
  class TimerOff < VBlank::Builder
    def initialize(**)
      super
      @console = @console.with(sound_timer_by_default: false)
    end
  end

  CHIME = VBlank::Audio::Score.new(plays_once: true, parts: [VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :A5)])])

  private def built(builder_class = TimerByDefault, &block)
    builder = builder_class.new(options: VBlank::Cartridge::Options.new(console: VBlank::Testing.console))
    builder.instance_eval do
      screen :bitmap
      enable_sound
      instance_eval(&block)
    end
    builder.finalize_program
    builder.program
  end

  private def wakes_of(program) = VBlank::IR::Tunes.effect_interrupt_rate(program)

  private def console_rate = VBlank::Console.described(VBlank::Testing.console).sound_timer_rate

  def test_a_game_with_a_sound_effect_gets_the_consoles_own_timer
    program = built { sound_effects :sfx, { chime: CHIME } }

    assert_equal console_rate, wakes_of(program)
  end

  def test_one_that_asks_for_legacy_sound_keeps_the_once_a_frame_sound
    program = built do
      legacy_sound
      sound_effects :sfx, { chime: CHIME }
    end

    assert_nil wakes_of(program)
  end

  def test_one_that_names_a_sound_driver_keeps_its_own_rate
    program = built do
      sound_driver interrupts_per_second: 100
      sound_effects :sfx, { chime: CHIME }
    end

    assert_equal 100, wakes_of(program)
  end

  def test_a_game_with_a_list_of_songs_gets_the_consoles_own_timer
    program = built { songs :music, { chime: CHIME } }

    assert_equal console_rate, wakes_of(program)
  end

  def test_a_game_with_a_song_block_gets_the_consoles_own_timer
    program = built { song(:tune) { note :C4, :quarter } }

    assert_equal console_rate, wakes_of(program)
  end

  # Each verb that makes a game's first sound, by itself.
  OPERATOR = { character: 0x21, level: 0, attack: 0xf0, sustain: 0x0f, wave: 0 }.freeze
  FIRST_SOUNDS = {
    beep: -> { beep 880 },
    noise: -> { noise },
    wave: -> { wave :sine, :C4 },
    sample: -> { sample :hit, pcm: [0, 40, -40, 0], rate: 8000 },
    adlib_effect: -> do
      adlib_effect :ping, ticks_per_second: 140, block: 4, pitches: [0x41, 0],
                          instrument: { modulator: OPERATOR, carrier: OPERATOR }
    end,
    song: -> { song(:tune) { note :C4, :quarter } },
    songs: -> { songs :music, { chime: CHIME } },
    sound_effects: -> { sound_effects :sfx, { chime: CHIME } }
  }.freeze

  # Refused on every console, so that a game does not break on the day its console gets the default.
  def test_legacy_sound_after_any_first_sound_is_refused_whether_or_not_the_console_has_the_default
    [TimerByDefault, TimerOff].product(FIRST_SOUNDS.to_a).each do |builder_class, (verb, first_sound)|
      error = assert_raises(ArgumentError, "#{verb} on #{builder_class}") do
        built(builder_class) do
          instance_exec(&first_sound)
          legacy_sound
        end
      end

      assert_match(/after the game's first sound/, error.message, "#{verb} on #{builder_class}")
    end
  end

  # The timer is carried by the songs and sound effects a game declares, so a game that only
  # beeps has nothing on it. A sound that puts every sound on the timer turns this round.
  def test_a_game_that_only_beeps_stays_on_the_once_a_frame_sound
    program = built do
      pass = var :pass, 0
      game_loop do
        pass += 1
        beep 880 if pass == 3
        noise if pass == 9
      end
    end

    assert_nil wakes_of(program)
  end

  def test_a_console_without_the_default_leaves_a_game_as_it_was
    %i[plain legacy].each do |way|
      program = built(TimerOff) do
        legacy_sound if way == :legacy
        sound_effects :sfx, { chime: CHIME }
      end

      assert_nil wakes_of(program), "#{way} on #{VBlank::Testing.console}"
    end
  end

  def test_legacy_sound_two_times_is_refused
    error = assert_raises(ArgumentError) do
      built do
        legacy_sound
        legacy_sound
      end
    end

    assert_match(/two times/, error.message)
  end

  def test_legacy_sound_with_a_sound_driver_is_refused_in_either_order
    after = assert_raises(ArgumentError) do
      built do
        sound_driver
        legacy_sound
      end
    end
    before = assert_raises(ArgumentError) do
      built do
        legacy_sound
        sound_driver
      end
    end

    assert_match(/Remove one of them/, after.message)
    assert_match(/Remove one of them/, before.message)
  end

  # A game that declares its recordings or beeps first names its driver afterwards, and must not
  # break on the day its console gets the default.
  def test_a_sound_driver_after_a_beep_or_a_recording_takes_the_defaults_place
    [TimerByDefault, TimerOff].each do |builder_class|
      [->(_) { beep 880 }, ->(_) { sample :hit, pcm: [0, 40, -40, 0], rate: 8000 }].each do |first|
        program = built(builder_class) do
          instance_exec(nil, &first)
          sound_driver interrupts_per_second: 100
          sound_effects :sfx, { chime: CHIME }
        end

        assert_equal 100, wakes_of(program), builder_class.name
      end
    end
  end

  # A `song` block takes the driver's settings where it is written. With the default on, a named
  # driver after one cannot take its place.
  def test_a_sound_driver_after_a_song_block_is_refused_where_the_block_got_the_default
    error = assert_raises(ArgumentError) do
      built do
        song(:tune) { note :C4, :quarter }
        sound_driver interrupts_per_second: 100
      end
    end

    assert_match(/after its songs or sound effects/, error.message)
  end

  # ...and without it the block stays off the timer. The verbs are called on the builder itself:
  # a block of a test file is built first on a plain builder, which has the run's console's own
  # default rather than TimerOff's.
  def test_a_sound_driver_after_a_song_block_leaves_the_block_off_the_timer_without_the_default
    builder = TimerOff.new(options: VBlank::Cartridge::Options.new(console: VBlank::Testing.console))
    builder.enable_sound
    builder.song(:tune) { note :C4, :quarter }
    builder.sound_driver interrupts_per_second: 100
    builder.sound_effects :sfx, { chime: CHIME }
    builder.finalize_program
    songs = builder.program.walk.select { |node| node.kind == :song }

    assert_equal [nil, 100], songs.map(&:interrupt_rate)
  end

  def test_a_sound_driver_named_twice_after_a_beep_is_refused
    error = assert_raises(ArgumentError) do
      built do
        beep 880
        sound_driver interrupts_per_second: 100
        sound_driver
      end
    end

    assert_match(/twice/, error.message)
  end

  def test_a_sound_driver_after_sound_effects_is_refused_with_or_without_the_default
    [TimerByDefault, TimerOff].each do |builder_class|
      error = assert_raises(ArgumentError) do
        built(builder_class) do
          sound_effects :sfx, { chime: CHIME }
          sound_driver
        end
      end

      assert_match(/after its songs or sound effects/, error.message, builder_class.name)
    end
  end
end
