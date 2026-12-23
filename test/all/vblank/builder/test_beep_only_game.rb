# frozen_string_literal: true

require "test_helper"

# A game whose only sounds are its own (`beep`, `noise`, `wave`) starts no sound timer. It is heard
# as the interpreter hears it with a game loop, with none and halting, whether it names a sound
# driver or not.
class TestBeepOnlyGame < Minitest::Test
  # A rate every console's timer can count.
  RATE = 125
  SHAPES = %i[loop no_loop halting].freeze
  SOUNDS = %i[beep noise wave].freeze

  SHAPES.each do |shape|
    define_method("test_a_beep_only_game_#{shape}_is_heard_as_the_interpreter_hears_it") do
      SOUNDS.each do |sounds|
        [nil, RATE].each do |rate|
          heard = game_player.run(game(shape, sounds, rate).program(console: VBlank::Testing.console), frames: 60).audio

          refute_empty heard.select { |entry| entry.first == sounds }, "#{sounds} at #{rate.inspect}"
        end
      end
    end
  end

  private def game(shape, sounds, rate)
    VBlank.game("BEEPONLY", consoles: %i[gba gbc snes genesis ps1 dos]) do
      enable_sound
      sound_driver interrupts_per_second: rate if rate
      sound = lambda do
        case sounds
        when :beep then beep :blip
        when :noise then noise :hit
        when :wave then wave :triangle, :A4
        end
      end
      case shape
      when :loop
        count = var(:count, 0)
        game_loop do
          sound.call if count % 20 == 5
          stop_wave if count == 40 && sounds == :wave
          count += 1
        end
      when :no_loop then sound.call
      else
        sound.call
        halt
      end
    end
  end
end
