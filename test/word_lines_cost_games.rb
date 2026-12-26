# frozen_string_literal: true

require "sprite_count_cost_games"

# What lines of words cost a frame, for each console's own cost test: five lines, two with a
# number, in a scene. Standing under a test that holds, they are held to the same lines declared
# above the game loop, which keep no record: both are the same sprites, so the difference is the
# flags, the copies, and how the console places a sprite whose test reads a flag. Under a test that
# does not hold, they are held to the game with no words, and long lines to short ones: a hidden
# line is one test however many letters it has. Every game moves one sprite.
module WordLinesCostGames
  # +console+'s game, with the lines in a scene under a test of +show+, or with +declared+ above
  # the loop. Start turns +show+ over, so no build knows it.
  def self.game(console, declared: false, show: 1, words: true)
    VBlank.game("WORDS", consoles: [console]) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      dot = sprite :dot, at: [100, 100]
      score = 1234
      lives = 3
      shown = show
      mode = :play
      if words && declared
        draw_text "SCORE", 8, 8, :white
        draw_number score, 56, 8, :white, digits: 4
        draw_text "LIVES", 8, 24, :white
        draw_number lives, 56, 24, :white, digits: 1
        draw_text "HIGH!", 8, 40, :white
      end
      scene(:play) do
        if words && !declared
          draw_text "SCORE", 8, 8, :white if shown == 1
          draw_number score, 56, 8, :white, digits: 4 if shown == 1
          draw_text "LIVES", 8, 24, :white if shown == 1
          draw_number lives, 56, 24, :white, digits: 1 if shown == 1
          draw_text "HIGH!", 8, 40, :white if shown == 1
        end
      end
      game_loop do
        dot.move :right, by: 1
        score += 1 if pressed(:a)
        lives += 1 if pressed(:b)
        shown = 1 - shown if pressed(:start)
        call mode
      end
    end
  end

  # +console+'s game with five lines of +letters+ letters each, under a test that does not hold.
  def self.hidden_words_game(console, letters:)
    words = "ABCDEFGHIJ"[0, letters]
    VBlank.game("HIDDEN", consoles: [console]) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      dot = sprite :dot, at: [100, 100]
      shown = 0
      mode = :play
      scene(:play) do
        draw_text words, 8, 8, :white if shown == 1
        draw_text words, 8, 24, :white if shown == 1
        draw_text words, 8, 40, :white if shown == 1
        draw_text words, 8, 56, :white if shown == 1
        draw_text words, 8, 72, :white if shown == 1
      end
      game_loop do
        dot.move :right, by: 1
        shown = 1 - shown if pressed(:start)
        call mode
      end
    end
  end

  # What 25 letters more cost in five lines that do not show.
  def self.share_of_hidden_letters(console)
    SpriteCountCostGames.share_beyond(console, hidden_words_game(console, letters: 7), hidden_words_game(console, letters: 2))
  end

  def self.share_of_keeping_records(console)
    SpriteCountCostGames.share_beyond(console, game(console), game(console, declared: true))
  end

  def self.share_of_hidden_lines(console)
    SpriteCountCostGames.share_beyond(console, game(console, show: 0), game(console, words: false))
  end
end
