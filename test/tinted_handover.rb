# frozen_string_literal: true

# A tint left on while a game changes screen: the game the tests of a tint across a change of
# screen play, on every console (test_tint_across_screens.rb) and on the Advance's alone
# (test_tint_across_screens_on_the_advance.rb).
module TintedHandover
  # Say one of the three screens: :plain, :tear_free or :tiled.
  def self.say_screen(builder, kind)
    case kind
    when :plain then builder.screen :bitmap
    when :tear_free then builder.screen :bitmap, tear_free: true
    else builder.screen :tiled
    end
  end

  private

  # Two scenes on two screens and a tint said once before the loop, which takes +ground+
  # toward +toward+. The game starts on +from+'s scene and moves to +to+'s on its fourth pass,
  # where it stays. +after_tint+ is said after the tint: nil, :fade_to_black_at_once, :tint_off,
  # :fade_to_black_half or :settled_redout.
  def tinted_handover(from, to, amount: 50, ground: :green, toward: :red, after_tint: nil)
    tile = Minitest::Test::SOLID_TILE
    screens = [from, to]
    VBlank.game("TINTED", consoles: [game_console], plain_ruby: :compiled) do
      TintedHandover.say_screen(self, from)
      image(:ground, "#" => ground) { tile }
      tiles :grass, "#" => :ground
      state = var :state, 0
      ticks = 0
      level = var :level, 0
      screens.each_with_index do |kind, i|
        scene :"screen#{i}" do
          TintedHandover.say_screen(self, kind)
          if kind == :tiled
            background :floor, tiles: :grass, map: Array.new(20) { "#" * 30 }
          else
            clear_screen ground
          end
        end
      end
      level = 50
      tint toward, amount == :worked_out ? level : amount
      case after_tint
      when :fade_to_black_at_once then fade :black, 0
      when :tint_off then tint :red, 0
      when :fade_to_black_half then fade :black, 50
      when :settled_redout then fade_out :red, frames: 2
      end
      game_loop do
        ticks += 1
        state = 1 if ticks == 4
        call({ 0 => :screen0, 1 => :screen1 }, number: :state)
      end
    end.program(console: game_console)
  end

  # The colour in the middle of the screen once the game is on its second screen.
  def shown_after_handover(handover)
    game_player.run(handover, frames: 10).screen.pixel(120, 80)
  end
end
