# frozen_string_literal: true

require "loop_cost_games"

# What taking the whole number out of one with a fraction costs, for each console's own cost test:
# a loop of turns that each set a variable to a whole variable (:whole), to a fraction's `floor`
# (:floor) or to its `to_i` (:to_i, which is `truncate`, toward zero). The fraction is one above
# zero, as a position is, so its `to_i` and its `floor` are the same number.
module WholePartCostGames
  # The game for +console+ whose turns take +take+, going round +turns+ times a pass.
  def self.game(console, take, turns)
    VBlank.game("WHOLE #{take} #{turns}", consoles: [console]) do
      screen :tiled
      image(:floor, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :floor
      background :field, tiles: :set, map: Array.new(28) { "#" * 32 }
      f = 37.5
      n = 37
      s = 0
      c = 0
      func(:go_round) do
        case take
        when :whole then repeat(turns) { s = n }
        when :floor then repeat(turns) { s = f.floor }
        when :to_i then repeat(turns) { s = f.to_i }
        end
      end
      game_loop do
        f += 0.25
        n += 1
        call :go_round
        c += s
      end
    end
  end

  # What one turn of +take+ costs on +console+, in the console's +frame_cycles+ a frame.
  def self.cycles_a_turn(console, take, frame_cycles)
    more, fewer = [LoopCostGames::MORE_TURNS, LoopCostGames::FEWER_TURNS].map do |turns|
      [turns, LoopCostGames.awake_share(console, game(console, take, turns))]
    end
    (more.last - fewer.last) * frame_cycles / (more.first - fewer.first)
  end
end
