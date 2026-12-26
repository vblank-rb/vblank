# frozen_string_literal: true

require "vblank"

# Small games for the tests of `assert_text` and `refute_text` (VBlank::Testing::Play). Each is a
# screen with words on it, and some of them a near miss: words covered, painted over, in the
# background's colour, or art with the shape of a letter in it.
module PlayTextGame
  # The pixels of a letter of a picture font, from +rows+ of "#", "o" and ".".
  def self.pixels(rows) = rows.flat_map { |row| row.chars.map { |mark| { "#" => :red, "o" => :yellow }.fetch(mark, :transparent) } }

  LETTER_G = Ractor.make_shareable(pixels([".###.", "#...o", "#....", "#.###", "#...#", "o...#", ".###."]))
  LETTER_O = Ractor.make_shareable(pixels([".###.", "#...#", "o...o", "o...o", "o...o", "#...#", ".###."]))

  # The two 8x8 tiles that hold the word NO, letters drawn as the built-in font draws them.
  def self.word_tile(word, from)
    lit = {}
    VBlank::Graphics::Fonts.get(:default).each_pixel(word) { |x, y| lit[[x, y]] = true }
    Array.new(64) { |at| lit[[(at % 8) + from, at / 8]] ? :white : :transparent }
  end

  TILE_LEFT = Ractor.make_shareable(word_tile("NO", 0))
  TILE_RIGHT = Ractor.make_shareable(word_tile("NO", 8))

  # A solid 8x8 block, to stand over a letter.
  BLOCK = Ractor.make_shareable(Array.new(64, :blue))

  # Words and a number painted on a bitmap screen, the number beside its label and in a column of
  # its own. A adds 10 to the score.
  PAINTED = VBlank.game("PAINTED", consoles: %i[gba]) do
    score = 90
    game_loop do
      score += 10 if pressed(:a)
      clear_screen :black
      draw_text "YOU WIN", 40, 20, :white
      draw_text "SCORE", 8, 40, :white
      draw_number score, 60, 40, :yellow, digits: 5
      draw_text "PRESS START", 8, 60, :gray
      draw_text "LIVES:", 8, 80, :white
      draw_number 3, 60, 80, :white, digits: 1
    end
  end

  # The same words on a tiled screen, where each letter is a sprite, or a few letters are.
  TILED = VBlank.game("TILED", consoles: %i[gba]) do
    screen :tiled, backdrop: :black
    score = 90
    draw_text "YOU WIN", 40, 20, :white
    draw_text "SCORE", 8, 40, :white
    draw_number score, 60, 40, :yellow, digits: 5
    draw_text "PRESS START", 8, 60, :gray
    game_loop do
      score += 10 if pressed(:a)
    end
  end

  GRASS = Ractor.make_shareable(Array.new(64) { |at| ((at % 8) + (at / 8)).odd? ? :green : :blue })

  # Words over a background of tiles, every pixel of it in a color that is not the words'.
  FIELD = VBlank.game("FIELD", consoles: %i[gba]) do
    screen :tiled, backdrop: :black
    image :grass, width: 8, height: 8, data: PlayTextGame::GRASS
    tiles :land, "." => :grass
    background :ground, tiles: :land, map: Array.new(20, "." * 30)
    draw_text "SCORE 7", 40, 40, :white
    game_loop {}
  end

  # Words in the background's colour, and words faded and tinted as the buttons ask: up fades half
  # way to black, down all the way, right tints.
  COLOURED = VBlank.game("COLOURED", consoles: %i[gba]) do
    dim = 0
    wash = 0
    game_loop do
      dim = 50 if pressed(:up)
      dim = 100 if pressed(:down)
      wash = 60 if pressed(:right)
      clear_screen :black
      draw_text "SECRET", 40, 20, :black
      draw_text "PLAIN", 40, 40, :white
      tint :red, wash
      fade :black, dim
    end
  end

  # Words that hold other words, and a number that holds another.
  WHOLE = VBlank.game("WHOLE", consoles: %i[gba]) do
    game_loop do
      clear_screen :black
      draw_text "WINNER", 8, 8, :white
      draw_text "TWIN", 8, 20, :white
      draw_text "PAUSE", 8, 32, :white
      draw_text "YOU WON", 8, 44, :white
      draw_number 10, 8, 56, :white, digits: 2
      draw_text "SCORE:", 8, 68, :white
      # Two draws a letter's gap apart read as one word. Two draws farther apart read as two.
      draw_text "GO", 8, 80, :white
      draw_text "AL", 20, 80, :white
      draw_text "UP", 8, 92, :white
      draw_text "ON", 21, 92, :white
      # Dark words on a light panel, and words on a panel of their own colour, which are not there.
      fill_rect 100, 8, 60, 30, :yellow
      draw_text "DARK", 104, 12, :blue
      draw_text "GONE", 104, 24, :yellow
    end
  end

  # No words: a wall, a border, bars and a block with the outlines of letters inside it.
  ART = VBlank.game("ART", consoles: %i[gba]) do
    game_loop do
      clear_screen :black
      fill_rect 0, 0, 240, 2, :white
      fill_rect 0, 158, 240, 2, :white
      fill_rect 0, 0, 2, 160, :white
      fill_rect 238, 0, 2, 160, :white
      fill_rect 20, 20, 1, 7, :white
      fill_rect 40, 20, 5, 1, :white
      fill_rect 40, 26, 5, 1, :white
      fill_rect 42, 20, 1, 7, :white
      fill_rect 41, 19, 1, 1, :white
      fill_rect 60, 20, 9, 9, :white
      fill_rect 80, 20, 1, 8, :white
      fill_rect 80, 27, 6, 1, :white
      fill_rect 100, 23, 20, 1, :white
    end
  end

  # The title of a game, on two rows, and words that run off the right edge.
  ROWS = VBlank.game("ROWS", consoles: %i[gba]) do
    game_loop do
      clear_screen :black
      draw_text "GAME", 80, 40, :white
      draw_text "OVER", 80, 52, :white
      draw_text "HALF GONE", 196, 80, :white
    end
  end

  # A camera that moves the painted picture as the right button is pressed.
  MOVED = VBlank.game("MOVED", consoles: %i[gba]) do
    shift = 0
    game_loop do
      shift = 13 if pressed(:right)
      clear_screen :black
      draw_text "MOVED", 100, 60, :white
      camera shift, shift
    end
  end

  # A screen shown in blocks once A is down.
  BLOCKS = VBlank.game("BLOCKS", consoles: %i[gba]) do
    size = 1
    game_loop do
      size = 4 if pressed(:a)
      clear_screen :black
      draw_text "PAUSED", 40, 20, :white
      pixelate size
    end
  end

  # A background of letters that scrolls as the right button is held, under a word that stays.
  SCROLLED = VBlank.game("SCROLLED", consoles: %i[gba]) do
    screen :tiled, backdrop: :black
    canvas_x = 0
    image :word_left, width: 8, height: 8, data: PlayTextGame::TILE_LEFT
    image :word_right, width: 8, height: 8, data: PlayTextGame::TILE_RIGHT
    tiles :letters, "<" => :word_left, ">" => :word_right
    rows = [" " * 32] * 32
    rows[5] = "        <>" + (" " * 22)
    level = background :level, tiles: :letters, map: rows
    draw_text "HUD", 8, 8, :white
    game_loop do
      canvas_x += 1 if held(:right)
      level.scroll_to(canvas_x, 0)
    end
  end

  # A font that draws its letters as another font does, and letters a game draws with no gap.
  FONTS = VBlank.game("FONTS", consoles: %i[gba]) do
    font :copy, glyphs: { "H" => [[1, 0, 1], [1, 1, 1], [1, 0, 1]], "I" => [[1, 1, 1], [0, 1, 0], [1, 1, 1]] }
    font :tight, spacing: 0, glyphs: { "N" => [[1, 0, 0, 1], [1, 1, 0, 1], [1, 0, 1, 1], [0, 0, 0, 0]],
                                       "O" => [[0, 1, 1, 0], [1, 0, 0, 1], [0, 1, 1, 0], [0, 0, 0, 0]] }
    game_loop do
      clear_screen :black
      draw_text "HI", 20, 20, :white, font: :copy
      draw_text "ON", 20, 40, :white, font: :tight
      draw_number 42, 20, 60, :white, digits: 2, font: :tiny
    end
  end

  # A sprite over one letter of PAUSED, words painted out, and a line painted through a word.
  COVERED = VBlank.game("COVERED", consoles: %i[gba]) do
    image :block, width: 8, height: 8, data: PlayTextGame::BLOCK
    clear_screen :black
    draw_text "PAUSED", 40, 20, :white
    draw_text "HIDDEN", 40, 40, :white
    fill_rect 40, 40, 60, 10, :black
    draw_text "SCRATCH", 40, 60, :white
    fill_rect 40, 63, 20, 1, :red
    sprite :lid, image: :block, at: [70, 20]
    game_loop {}
  end

  # Words in a font of the game's own pictures, in two colours each.
  PICTURES = VBlank.game("PICTURES", consoles: %i[gba]) do
    image :letter_g, width: 5, height: 7, data: PlayTextGame::LETTER_G
    image :letter_o, width: 5, height: 7, data: PlayTextGame::LETTER_O
    font :art, pictures: { "G" => :letter_g, "O" => :letter_o }, spacing: 1
    dim = 0
    game_loop do
      dim = 50 if pressed(:up)
      dim = 100 if pressed(:down)
      clear_screen :black
      draw_text "GO", 50, 30, font: :art
      fade :black, dim
    end
  end

  # A number and a label between two words, in colours of their own, and a number in a font of
  # another height between two others. Under them, a label beside a shorter number whose top is
  # three rows down. NOW is drawn a letter at a time, each in a color of its own.
  BETWEEN = VBlank.game("BETWEEN", consoles: %i[gba]) do
    game_loop do
      clear_screen :black
      draw_text "SCORE", 8, 8, :white
      draw_number 0, 56, 8, :yellow, digits: 1
      draw_text "LIVES", 70, 8, :green
      draw_number 3, 112, 8, :white, digits: 1
      draw_text "MAX", 8, 24, :white
      draw_number 4, 40, 25, :red, digits: 1, font: :tiny
      draw_number 9, 56, 24, :white, digits: 1
      draw_text "N", 8, 70, :yellow
      draw_text "O", 14, 70, :red
      draw_text "W", 20, 70, :white
      draw_text "TIME", 8, 50, :white
      draw_number 7, 48, 53, :white, digits: 1, font: :tiny
    end
  end

  # A word, and dots painted in the shape of small letters, a font the game does not write with.
  DOTTED = VBlank.game("DOTTED", consoles: %i[gba]) do
    screen :bitmap
    draw_text "HI", 8, 8, :white
    small = VBlank::Graphics::Fonts.get(:tiny)
    small.each_pixel("42") { |x, y| fill_rect 40 + x, 40 + y, 1, 1, :white }
    game_loop {}
  end

  # Words over a status bar.
  BAR = VBlank.game("BARGAME", consoles: %i[gba]) do
    screen :tiled, backdrop: :black
    image :green_tile, width: 8, height: 8, data: Array.new(64, :green)
    tiles :bar_tiles, "#" => :green_tile
    status_bar :hud, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: 144
    draw_text "LEVEL 2", 8, 148, :white
    game_loop {}
  end
end
