# frozen_string_literal: true

require "test_helper"
require "play_on_console_cases"
require "broken_advance_lowering"

# A test's own `play` run on the Advance's cartridge, as `rake test:consoles` runs it.
class TestGbaPlayOnConsole < Minitest::Test
  include PlayOnConsoleCases

  CONSOLE = :gba

  # A square that moves right two pixels a pass held right, keeping where it has been.
  KEEPSAKE = VBlank.game("KEEPSAKE", consoles: %i[gba gbc]) do
    x = 20
    far = 0
    trail = list :trail, capacity: 40
    best = save_var :best, 0
    game_loop do
      if held(:right)
        x += 2
        trail.push(299 + x)
        best = 0 - (x * 1000)
      end
      far = 1 if x > 22
      clear_screen :black
      fill_rect x, 40, 8, 8, :green
    end
  end

  # Writes its save on every pass.
  EVERY_PASS = VBlank.game("EVERY PASS", consoles: %i[gba]) do
    steps = save_var :steps, 0
    game_loop { steps += 1 }
  end

  # Made before a Ractor runs a test, which cannot make it.
  VBlank::Testing::CartridgeCheckedPlayer.for(CONSOLE)

  # The Advance's run does not compare the picture or the sound yet, so a build wrong in either
  # passes there, and a case that asks for the sound on the sound timer would show nothing: two
  # cases about the picture and five about the sound timer.
  undef_method :test_a_wrong_first_picture_fails_a_play_of_no_steps,
               :test_a_wrong_picture_of_a_game_that_ends_fails_a_play_of_no_steps,
               :test_a_beep_on_the_last_pass_is_checked_on_the_sound_timer,
               :test_a_noise_on_the_last_pass_is_checked_on_the_sound_timer,
               :test_a_beep_on_the_last_pass_beside_a_song_alone_is_checked,
               :test_a_wrong_beep_on_the_last_pass_fails_on_the_sound_timer,
               :test_a_missing_beep_on_the_last_pass_fails_on_the_sound_timer

  def test_a_second_play_starts_from_the_save_the_first_one_left
    first = play(EVERY_PASS) { wait frames: 5 }
    play(EVERY_PASS, save: first.save) { wait frames: 5 }

    assert_equal 2, console_plays_checked
  end

  def test_a_wrong_addition_fails_the_play_and_names_the_step
    assert_play_caught(BrokenAdvanceLowering::AddTakesAway, "step 2, hold right for 5 frames")
  end

  def test_a_wrong_comparison_fails_the_play_and_names_the_step
    assert_play_caught(BrokenAdvanceLowering::ComparesBackwards, "step 1, wait 2 frames")
  end

  def test_a_list_write_past_a_byte_fails_the_play_and_names_the_step
    assert_play_caught(BrokenAdvanceLowering::ListKeepsLowByte, "step 2, hold right for 5 frames")
  end

  def test_a_save_byte_fails_the_play
    assert_play_caught(BrokenAdvanceLowering::SaveDropsTopByte, "save memory at 0x7: cartridge has 0x00, Reference 0xFF")
  end

  private

  def wait_two_then_hold_right
    wait frames: 2
    hold :right, frames: 5
  end

  # The right build passes the play, and the build with +fault+ fails it with +words+.
  def assert_play_caught(fault, words)
    play(KEEPSAKE) { wait_two_then_hold_right }
    @player_class = player_of_console do
      define_method(:new_backend) { BrokenAdvanceLowering.with(fault).new }
      private :new_backend
    end
    failure = assert_raises(Minitest::Assertion) { play(KEEPSAKE) { wait_two_then_hold_right } }

    assert_includes failure.message, "Game Boy Advance"
    assert_includes failure.message, words
  end
end
