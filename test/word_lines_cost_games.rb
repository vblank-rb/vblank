# frozen_string_literal: true

require "sprite_count_cost_games"

# What keeping the record of a line of words costs a frame, for each console's own cost test: five
# lines, two with a number, standing still under a test in a scene, against the same lines declared
# above the game loop, which keep no record. Both are the same sprites, so the difference is the
# flags, the copies, and how the console places a sprite whose test reads a flag.
module WordLinesCostGames
  # +console+'s game, with the lines in a scene under a test, or with +declared+ above the loop.
  def self.game(console, declared: false)
    VBlank.game("WORDS", consoles: [console]) do
      screen :tiled
      score = 1234
      lives = 3
      show = 1
      mode = :play
      if declared
        draw_text "SCORE", 8, 8, :white
        draw_number score, 56, 8, :white, digits: 4
        draw_text "LIVES", 8, 24, :white
        draw_number lives, 56, 24, :white, digits: 1
        draw_text "HIGH!", 8, 40, :white
      end
      scene(:play) do
        unless declared
          draw_text "SCORE", 8, 8, :white if show == 1
          draw_number score, 56, 8, :white, digits: 4 if show == 1
          draw_text "LIVES", 8, 24, :white if show == 1
          draw_number lives, 56, 24, :white, digits: 1 if show == 1
          draw_text "HIGH!", 8, 40, :white if show == 1
        end
      end
      game_loop do
        score += 1 if pressed(:a)
        lives += 1 if pressed(:b)
        show = 0 if pressed(:start)
        call mode
      end
    end
  end

  def self.share_of_keeping_records(console)
    SpriteCountCostGames.share_beyond(console, game(console), game(console, declared: true))
  end
end
