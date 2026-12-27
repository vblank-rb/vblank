# frozen_string_literal: true

require "test_helper"

# A game is read again each time a build finds a place it did not know the game changes. A mistake
# in the written words alone cannot be lifted by a later reading, so the build ends with it after
# the reading that met it.
class TestWrittenMistakes < Minitest::Test
  Lamp = Struct.new(:at)
  Settings = Struct.new(:tune, :level, :button, :color)
  READINGS = :written_mistake_readings
  TUNES = { 1 => :tune, 2 => :other }.freeze
  BUTTONS = %i[a b].freeze

  def test_a_right_game_of_this_shape_is_read_twice
    error, readings = build_counting { |_tune, _hero| nil }

    assert_nil error
    assert_equal 2, readings
  end

  def test_a_renamed_option_stops_after_the_first_reading
    assert_told_at_once(ArgumentError, "`this_frame:` has a new name") { |tune, _| play_song tune, this_frame: true }
  end

  def test_an_unknown_option_of_a_verb_that_takes_them_stops_after_the_first_reading
    assert_told_at_once(ArgumentError, "unknown keyword: :loud") { |_, _| beep 440, loud: true }
  end

  def test_a_verb_that_does_not_exist_stops_after_the_first_reading
    assert_told_at_once(VBlank::RubyCompiler::Refused, "`play_sonnng`") { |tune, _| play_sonnng tune }
  end

  def test_a_song_that_no_line_declares_stops_after_the_first_reading
    assert_told_at_once(ArgumentError, "The song :tunes is not defined") { |_, _| play_song :tunes }
  end

  def test_a_colour_that_does_not_exist_stops_after_the_first_reading
    assert_told_at_once(ArgumentError, "unknown color: reed") { |_, _| draw_number 1, 0, 0, :reed }
  end

  def test_a_button_that_does_not_exist_stops_after_the_first_reading
    assert_told_at_once(ArgumentError, "jump is not a known button") { |_, hero| hero.hide if held(:jump) }
  end

  def test_the_mistakes_of_one_reading_are_told_together
    error, readings = build_counting do |tune, _|
      play_song tune, this_frame: true
      beep 440, loud: true
    end

    assert_equal 1, readings
    assert_includes error.message, "2 lines of game code cannot run"
    assert_includes error.message, "`this_frame:` has a new name"
    assert_includes error.message, "unknown keyword: :loud"
    refute_includes error.message, "can find more mistakes"
  end

  def test_a_refusal_that_a_later_reading_can_lift_is_left_out_and_said_to_be
    error, readings = build_counting do |tune, hero|
      play_song tune, this_frame: true
      hero.wiggle
    end

    assert_equal 1, readings
    assert_includes error.message, "`this_frame:` has a new name"
    refute_includes error.message, "wiggle"
    assert_includes error.message, "The build can find more mistakes when you fix this one."
  end

  def test_a_refusal_that_a_later_reading_can_lift_is_read_on
    error, readings = build_counting { |_, hero| hero.wiggle }

    assert_includes error.message, "wiggle"
    assert_equal 2, readings
  end

  def test_an_unknown_option_of_a_verb_that_draws_stops_after_the_first_reading
    assert_told_at_once(ArgumentError, "unknown keyword: :zize") { |_, _| draw_number 1, 0, 0, :red, zize: 2 }
    assert_told_at_once(ArgumentError, "unknown keyword: :zize") { |_, _| draw_text "HI", 0, 0, :red, zize: 2 }
    assert_told_at_once(ArgumentError, "wrong number of arguments") { |_, _| pixel 0, 0, :red, zize: 2 }
  end

  # A name, a button or a color that the line does not write is one the game keeps or works out.
  # It is wrong as setup left it, and right when the line runs.
  def test_a_tune_the_game_works_out_is_read_on
    assert_builds { |s| play_song TUNES[s.level] if s.level.positive? }
    assert_builds { |s| play_song s.tune if s.level.positive? }
    assert_builds { |s| play_song s.tune if s.tune != :none }
    assert_builds { |s| play_song [:tune, :other][s.level] if s.level.positive? }
    assert_builds { |s| play_song :"tune_#{s.level}" if s.level.positive? }
  end

  def test_a_button_the_game_works_out_is_read_on
    assert_builds { |s| play_song :tune if held(s.button) && s.level.positive? }
    assert_builds { |s| play_song :tune if s.level.positive? && held(BUTTONS[s.level]) }
  end

  def test_a_color_the_game_works_out_is_read_on
    assert_builds { |s| draw_number 1, 0, 0, s.color if s.level.positive? }
    assert_builds { |s| draw_number 1, 0, 0, (s.level.zero? ? :none : :red) if s.level.positive? }
    assert_builds { |s| draw_number 1, 0, 0, { 1 => :red, 2 => :blue }[s.level] || :white if held(:b) }
  end

  def test_a_song_the_game_takes_from_an_array_is_read_on
    error, = build_counting do |_, _|
      queue = @kept_queue
      queue.push(:tune) if pressed(:b)
      play_song queue.shift if pressed(:a)
    end

    assert_nil error, error&.message
  end

  def test_a_tune_a_scene_picks_for_a_level_another_scene_sets_builds
    assert_builds do |_|
      level = @kept_fields
      mode = :title
      scene(:play) { play_song TUNES[level.level] if pressed(:a) }
      scene(:title) do
        if pressed(:b)
          level.level = 1
          mode = :play
        end
      end
      call mode
    end
  end

  # An option handed on by `**` is not written at the call.
  def test_an_option_handed_on_by_a_splat_is_read_on
    error, readings = build_counting do |_, _|
      options = { loud: true }
      beep 440, **options
    end

    assert_includes error.message, "unknown keyword: :loud"
    assert_equal 2, readings
  end

  def test_a_song_part_whose_instrument_a_line_of_the_loop_declares_still_builds
    error, = build_counting(plays: :piano) do |tune, _|
      instrument :piano, pcm: [0, 60, 0, -60] * 8
      play_song tune
    end

    assert_nil error
  end

  def test_a_song_part_whose_instrument_a_branch_read_later_declares_still_builds
    error, = build_counting(plays: :piano) do |tune, _|
      instrument :piano, pcm: [0, 60, 0, -60] * 8 if @kept_fields.level == 1
      @kept_fields.level = 1
      play_song tune
    end

    assert_nil error, error&.message
  end

  private

  # Builds a game whose loop runs +line+, given the Struct of what the game keeps: each is wrong as
  # setup leaves it, and A sets them right.
  def assert_builds(&line)
    error, = build_counting do |_, _|
      s = @kept_fields
      instance_exec(s, &line)
      if pressed(:a)
        s.tune = :tune
        s.level = 1
        s.button = :b
        s.color = :red
      end
    end

    assert_nil error, error&.message
  end

  def assert_told_at_once(kind, words, &line)
    error, readings = build_counting(&line)

    assert_instance_of kind, error
    assert_includes error.message, words
    assert_equal 1, readings
  end

  # Builds a game whose loop runs +line+, and gives the error that stopped it, or nil, with the
  # number of times it was read. The game is read twice, since setup reads a place the loop
  # changes. +plays+ names the instrument of the song's part.
  def build_counting(plays: nil, &line)
    # Counted outside the game: a build that reads again puts the game's own locals back.
    Ractor.current[READINGS] = 0
    err = StringIO.new
    VBlank.build("WRITTEN", console: :gba, out: StringIO.new, err: err) do
      Ractor.current[READINGS] += 1
      screen :tiled
      image :dot, width: 8, height: 8, data: Array.new(64, :red)
      tune = song(:tune) { plays ? voice(:melody, plays: plays) { note :C4, :quarter } : note(:C4, :quarter) }
      song(:other) { note :E4, :quarter }
      song(:tune_1) { note :E4, :quarter }
      @kept_fields = Settings.new(:none, 0, nil, :none)
      @kept_queue = %i[tune other]
      hero = sprite :dot, at: [0, 0]
      lamp = Lamp.new(0)
      game_loop do
        hero.x += 1 if lamp.at == 1
        lamp.at = 1
        instance_exec(tune, hero, &line)
      end
    end
    [nil, Ractor.current[READINGS]]
  rescue StandardError => e
    [e, Ractor.current[READINGS]]
  end
end
