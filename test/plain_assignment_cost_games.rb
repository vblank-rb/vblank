# frozen_string_literal: true

# What each console's cartridge spends on a number changed by plain assignment (`x = x.clamp(0, 9)`,
# `dx = -dx`), held to what the verbs that used to change a game's `var` in place (`x.clamp!(0, 9)`,
# `dx.flip!`) cost. Those verbs are gone and these numbers are what they cost, measured on the
# commit before they were removed with the verb's game and the plain game built side by side
# (49cd970c0, each game's size once, and what a second copy of its line adds). A line of plain
# assignment must build no bigger than the verb's did, so the pins go down when the build gets
# smaller and never up. Each game is written out in full because the compiler reads a game's own
# lines.
module PlainAssignmentCostGames
  NAMES = %w[clamp! flip! abs! negate_abs! increase! decrease! store! approach! bounce!].freeze

  # The bytes of cartridge that a game of one line of each step took as the verb, by console and
  # step (the size of the game, the padding left out).
  VERB_GAME_BYTES = {
    gba: { "clamp!" => 681, "flip!" => 658, "abs!" => 665, "negate_abs!" => 665, "increase!" => 662,
           "decrease!" => 662, "store!" => 656, "approach!" => 703, "bounce!" => 699 },
    gbc: { "clamp!" => 5919, "flip!" => 5949, "abs!" => 5949, "negate_abs!" => 5971, "increase!" => 5921,
           "decrease!" => 5921, "store!" => 5918, "approach!" => 5998, "bounce!" => 6036 },
    snes: { "clamp!" => 4269, "flip!" => 4256, "abs!" => 4260, "negate_abs!" => 4268, "increase!" => 4245,
            "decrease!" => 4245, "store!" => 4239, "approach!" => 4308, "bounce!" => 4320 }
  }.freeze

  # What a second copy of the step added to that game as the verb.
  VERB_LINE_BYTES = {
    gba: { "clamp!" => 31, "flip!" => 8, "abs!" => 15, "negate_abs!" => 15, "increase!" => 12,
           "decrease!" => 12, "store!" => 6, "approach!" => 53, "bounce!" => 53 },
    gbc: { "clamp!" => 28, "flip!" => 23, "abs!" => 23, "negate_abs!" => 44, "increase!" => 16,
           "decrease!" => 16, "store!" => 13, "approach!" => 95, "bounce!" => 112 },
    snes: { "clamp!" => 48, "flip!" => 23, "abs!" => 27, "negate_abs!" => 35, "increase!" => 12,
            "decrease!" => 12, "store!" => 6, "approach!" => 76, "bounce!" => 86 }
  }.freeze

  # Each game that changes plain numbers by assignment, the step written once, built as +console+.
  def self.plain_games(console)
    {
      "clamp!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          x = x.clamp(0, 100)
          wait_vblank
        end
      end,
      "flip!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          dx = -dx
          wait_vblank
        end
      end,
      "abs!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          dx = dx.abs
          wait_vblank
        end
      end,
      "negate_abs!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          dx = -dx.abs
          wait_vblank
        end
      end,
      "increase!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          x += 3
          wait_vblank
        end
      end,
      "decrease!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          x -= 3
          wait_vblank
        end
      end,
      "store!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          x = 7
          wait_vblank
        end
      end,
      "approach!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          x += (40 - x).clamp(-2, 2)
          wait_vblank
        end
      end,
      "bounce!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          dx = dx.abs if x <= 0
          dx = -dx.abs if x >= 100
          wait_vblank
        end
      end
    }
  end

  # Each game that changes plain numbers by assignment, the step written twice, built as +console+.
  def self.plain_games_twice(console)
    {
      "clamp!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          x = x.clamp(0, 100)
          x = x.clamp(0, 100)
          wait_vblank
        end
      end,
      "flip!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          dx = -dx
          dx = -dx
          wait_vblank
        end
      end,
      "abs!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          dx = dx.abs
          dx = dx.abs
          wait_vblank
        end
      end,
      "negate_abs!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          dx = -dx.abs
          dx = -dx.abs
          wait_vblank
        end
      end,
      "increase!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          x += 3
          x += 3
          wait_vblank
        end
      end,
      "decrease!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          x -= 3
          x -= 3
          wait_vblank
        end
      end,
      "store!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          x = 7
          x = 7
          wait_vblank
        end
      end,
      "approach!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          x += (40 - x).clamp(-2, 2)
          x += (40 - x).clamp(-2, 2)
          wait_vblank
        end
      end,
      "bounce!" => VBlank.build("PLAIN", console: console, out: nil, err: nil) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          dx = dx.abs if x <= 0
          dx = -dx.abs if x >= 100
          dx = dx.abs if x <= 0
          dx = -dx.abs if x >= 100
          wait_vblank
        end
      end
    }
  end

  # The bytes of +rom+ that are not the cartridge's padding.
  def self.size_of(rom)
    bytes = rom.respond_to?(:bytes) ? rom.bytes : rom.buffer
    bytes.each_byte.count { |byte| !byte.zero? && byte != 0xFF }
  end

  # Asserts that each plain spelling builds no bigger than its verb did on +console+, as a game and
  # as one more line of it.
  def assert_plain_assignments_cost_no_more(console)
    once = PlainAssignmentCostGames.plain_games(console)
    twice = PlainAssignmentCostGames.plain_games_twice(console)
    PlainAssignmentCostGames::NAMES.each do |name|
      game = PlainAssignmentCostGames.size_of(once.fetch(name))
      line = PlainAssignmentCostGames.size_of(twice.fetch(name)) - game
      verb_game = PlainAssignmentCostGames::VERB_GAME_BYTES.fetch(console).fetch(name)
      verb_line = PlainAssignmentCostGames::VERB_LINE_BYTES.fetch(console).fetch(name)
      assert_operator game, :<=, verb_game, "#{name}: a game of the plain line on #{console} is #{game} bytes, the verb's was #{verb_game}"
      assert_operator line, :<=, verb_line, "#{name}: one more plain line on #{console} adds #{line} bytes, the verb's added #{verb_line}"
    end
  end
end
