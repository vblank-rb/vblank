# frozen_string_literal: true

require "test_helper"
require "stringio"

# A sound written above the game's own `enable_sound`, which some consoles do not play: the sound is
# switched on where the line runs. The build says so and names both lines.
class TestIRGuardrailSoundBeforeEnableSound < Minitest::Test
  CLIP = Ractor.make_shareable(([60] * 8 + [-60] * 8) * 100)

  private def build_warnings(&game)
    err = StringIO.new
    VBlank.build("SOUNDS", console: :gba, out: StringIO.new, err: err, &game)
    err.string
  end

  private def line_of(marker) = File.readlines(__FILE__).index { |line| line.include?(marker) } + 1

  private def assert_warned(said, verb, play:, enable:)
    name = File.basename(__FILE__)
    assert_match(/#{verb} is written before `enable_sound` \([^)]*#{name}:#{line_of(enable)}\)/, said)
    assert_match(/#{name}:#{line_of(play)}\)$/, said)
    assert_match(/move `enable_sound` to the top of the game, or remove it/, said)
  end

  def test_a_song_of_a_scene_written_before_the_scene_that_switches_the_sound_on
    said = build_warnings do
      song(:title) { note :C4, :whole }
      mode = 0
      scene(:intro) do
        play_song :title # the scene's song
        mode = 1
      end
      scene(:playing) { enable_sound } # the later scene's line
      game_loop { call({ 0 => :intro, 1 => :playing }, number: mode) }
    end

    assert_warned said, "`play_song`", play: "# the scene's song", enable: "# the later scene's line"
  end

  def test_a_beep_of_a_menu_written_before_the_button_that_switches_the_sound_on
    said = build_warnings do
      game_loop do
        beep 440 if pressed(:a) # the menu's beep
        enable_sound if pressed(:start) # the start button
      end
    end

    assert_warned said, "`beep`", play: "# the menu's beep", enable: "# the start button"
  end

  def test_a_beep_above_enable_sound_as_the_game_sets_up
    said = build_warnings do
      beep 440, decay: :none # beep at setup
      enable_sound # sound at setup
      game_loop {}
    end

    assert_warned said, "`beep`", play: "# beep at setup", enable: "# sound at setup"
  end

  def test_a_recording_played_above_enable_sound
    said = build_warnings do
      boom = sample :boom, pcm: CLIP, rate: 8000
      pass = 0
      game_loop do
        pass += 1
        boom.play if pass == 3 # the recording
        enable_sound if pass == 6 # after the recording
      end
    end

    assert_warned said, "A recording's `play`", play: "# the recording", enable: "# after the recording"
  end

  def test_nothing_is_said_of_a_sound_written_after_enable_sound
    said = build_warnings do
      enable_sound
      beep 440
      game_loop { noise :hit if pressed(:a) }
    end

    refute_match(/`enable_sound`/, said)
  end

  def test_nothing_is_said_where_the_game_has_no_enable_sound
    said = build_warnings { game_loop { beep 440 if pressed(:a) } }

    refute_match(/`enable_sound`/, said)
  end

  def test_nothing_is_said_of_a_sound_in_a_routine_nothing_calls
    said = build_warnings do
      func(:unused) { beep 440 }
      enable_sound
      game_loop {}
    end

    refute_match(/`enable_sound`/, said)
  end

  def test_nothing_is_said_where_enable_sound_is_in_a_routine_nothing_calls
    said = build_warnings do
      beep 440
      func(:unused) { enable_sound }
      game_loop {}
    end

    refute_match(/`enable_sound`/, said)
  end

  # A list of songs switches the sound on as the game starts, so the beep above it is heard.
  def test_nothing_is_said_where_a_list_of_songs_has_the_sound_on_from_the_start
    score = VBlank::Audio::Score
    tune = score.new(length: 30, parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :A4)])])
    said = build_warnings do
      beep 440
      songs :music, [tune]
      enable_sound
      game_loop {}
    end

    refute_match(/`enable_sound`/, said)
  end
end
