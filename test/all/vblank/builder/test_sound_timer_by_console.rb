# frozen_string_literal: true

require "test_helper"

# A game for two consoles that names no `sound_driver` is on the sound timer when it
# is built for one that has the timer by default (the PlayStation), and on the
# once-a-frame sound when it is built for one that does not (the Advance). That holds
# however the game is built: the cartridge's build, the tree a game's tests play, and
# the program the C, web and Ruby builds and the window of `vblank run` are made from.
class TestSoundTimerByConsole < Minitest::Test
  def test_the_playstations_builds_are_on_its_sound_timer
    rate = VBlank::Console.described(:ps1).sound_timer_rate

    programs_of(game, :ps1).each do |built_for, program|
      assert_equal rate, VBlank::IR::Tunes.effect_interrupt_rate(program), built_for.to_s
    end
  end

  def test_the_advances_builds_of_the_same_game_are_not
    programs_of(game, :gba).each do |built_for, program|
      assert_nil VBlank::IR::Tunes.effect_interrupt_rate(program), built_for.to_s
    end
  end

  private def game
    VBlank.game("TWO CONSOLES", consoles: %i[gba ps1]) do
      screen :bitmap
      enable_sound
      song(:tune) { note :C4, :quarter }
      play_song :tune
      game_loop { wait_vblank }
    end
  end

  private def programs_of(game, console)
    cartridge = nil
    game.build_rom(out: nil, err: StringIO.new, profile: false, console: console,
                   on_read: ->(read) { cartridge = read.program })

    { cartridge: cartridge,
      tests: game.program(console: console),
      computer: game.checked_program(err: StringIO.new, console: console) }
  end
end
