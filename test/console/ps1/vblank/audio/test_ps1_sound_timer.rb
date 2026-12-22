# frozen_string_literal: true

require "test_helper"

# A game on the PlayStation's sound timer sounds at the speed it did when its sound was walked
# once a frame (`legacy_sound`). A wobble is stepped once a wake, so a timer that woke twice a
# frame would swing every note twice as fast.
class TestPS1SoundTimer < Minitest::Test
  FRAMES = 60

  def test_a_wobble_on_the_timer_steps_as_often_as_on_the_old_sound
    old = wobble_steps(on_timer: false)

    assert_operator old, :>, 10, "the note wobbles"
    assert_in_delta old, wobble_steps(on_timer: true), 1
  end

  def test_a_song_with_no_sound_driver_plays_on_the_sound_timer
    game = VBlank.game("NOTHING WRITTEN", consoles: [game_console]) do
      screen :bitmap
      enable_sound
      song(:tune) { note :C4, :quarter }
      play_song :tune
      game_loop { wait_vblank }
    end
    program = game.program(console: game_console, for_computer: computer_run?)
    player = game_player
    player.run(program, frames: FRAMES)

    assert_equal VBlank::Console.described(game_console).sound_timer_rate, VBlank::IR::Tunes.effect_interrupt_rate(program)
    assert(player.audio.any? { |entry| entry.first == :note }, "the song plays")
  end

  # How many times the pitch moved in FRAMES frames of one wobbling note.
  private def wobble_steps(on_timer:)
    game = VBlank.game("WOBBLE", consoles: [game_console]) do
      screen :bitmap
      enable_sound
      on_timer ? sound_driver : legacy_sound
      song(:tune) do
        tempo 150
        voice :lead do |v|
          v.vibrato depth: 3, speed: 2, after: 4
          v.note :C5, :whole
        end
      end
      play_song :tune
      game_loop { wait_vblank }
    end
    player = game_player
    player.run(game.program(console: game_console, for_computer: computer_run?), frames: FRAMES)
    player.audio.count { |entry| entry.first == :wobble }
  end
end
