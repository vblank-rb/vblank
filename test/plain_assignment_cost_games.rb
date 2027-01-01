# frozen_string_literal: true

# What each console's cartridge spends on a number changed by plain assignment (`x = x.clamp(0, 9)`,
# `dx = -dx`), held to what the verbs that used to change a game's `var` in place (`x.clamp!(0, 9)`,
# `dx.flip!`) cost. Those verbs are gone and these numbers are what they cost, measured on the
# commit before they were removed with the verb's game and the plain game built side by side
# (49cd970c0).
#
# Each number is a difference: what the game with the step took over the same game without it, and
# what a second copy of the step's line added. The console's start-up code is in both games, so it
# can change without moving a number. A line of plain assignment must build no bigger than the
# verb's did, so the pins go down when the build gets smaller and never up. Each game is written
# out in full because the compiler reads a game's own lines.
#
# The Super Nintendo's numbers are counted another way (#size_of): every byte of code, the noughts
# of an address among them, so code that only moved cannot count for more or less. They are what
# the plain lines themselves cost, measured that way on ef6bf7379.
module PlainAssignmentCostGames
  NAMES = %w[clamp! flip! abs! negate_abs! increase! decrease! store! approach! bounce!].freeze

  # The bytes of cartridge that one line of each step added, as the verb, to a game without it, by
  # console and step (the padding left out).
  VERB_STEP_BYTES = {
    gba: { "clamp!" => 31, "flip!" => 8, "abs!" => 15, "negate_abs!" => 15, "increase!" => 12,
           "decrease!" => 12, "store!" => 6, "approach!" => 53, "bounce!" => 49 },
    gbc: { "clamp!" => 14, "flip!" => 44, "abs!" => 44, "negate_abs!" => 66, "increase!" => 16,
           "decrease!" => 16, "store!" => 13, "approach!" => 93, "bounce!" => 131 },
    snes: { "clamp!" => 63, "flip!" => 8, "abs!" => 10, "negate_abs!" => 14, "increase!" => 15,
            "decrease!" => 15, "store!" => 7, "approach!" => 83, "bounce!" => 59 }
  }.freeze

  # What a second copy of the step added to that game as the verb.
  VERB_LINE_BYTES = {
    gba: { "clamp!" => 31, "flip!" => 8, "abs!" => 15, "negate_abs!" => 15, "increase!" => 12,
           "decrease!" => 12, "store!" => 6, "approach!" => 53, "bounce!" => 53 },
    gbc: { "clamp!" => 28, "flip!" => 23, "abs!" => 23, "negate_abs!" => 44, "increase!" => 16,
           "decrease!" => 16, "store!" => 13, "approach!" => 95, "bounce!" => 112 },
    snes: { "clamp!" => 74, "flip!" => 8, "abs!" => 11, "negate_abs!" => 12, "increase!" => 15,
            "decrease!" => 15, "store!" => 7, "approach!" => 82, "bounce!" => 58 }
  }.freeze

  # The games' shape with no step in it, built as +console+.
  def self.stepless_game(console)
    VBlank.build("PLAIN", console: console, out: nil, err: nil) do
      x = 0
      dx = 2
      game_loop do
        dx = 1 if pressed(:a)
        x += dx
        wait_vblank
      end
    end
  end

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

  # The bytes of +rom+ that are not the cartridge's padding: for the Super Nintendo's, every byte
  # of the first bank up to the padding that runs to its header, and for the others, each byte that
  # is neither nought nor all ones.
  def self.size_of(rom)
    if rom.is_a?(VBlank::Cartridge::SNESROM)
      return rom.bytes.byteslice(0, VBlank::Console::SNESHardware::HEADER_AT).sub(/[\x00\xFF]+\z/n, "".b).bytesize
    end

    bytes = rom.respond_to?(:bytes) ? rom.bytes : rom.buffer
    bytes.each_byte.count { |byte| !byte.zero? && byte != 0xFF }
  end

  # Asserts that each plain spelling builds no bigger than its verb did on +console+, as a step in a
  # game and as one more line of it.
  def assert_plain_assignments_cost_no_more(console)
    stepless = PlainAssignmentCostGames.size_of(PlainAssignmentCostGames.stepless_game(console))
    once = PlainAssignmentCostGames.plain_games(console)
    twice = PlainAssignmentCostGames.plain_games_twice(console)
    PlainAssignmentCostGames::NAMES.each do |name|
      game = PlainAssignmentCostGames.size_of(once.fetch(name))
      step = game - stepless
      line = PlainAssignmentCostGames.size_of(twice.fetch(name)) - game
      verb_step = PlainAssignmentCostGames::VERB_STEP_BYTES.fetch(console).fetch(name)
      verb_line = PlainAssignmentCostGames::VERB_LINE_BYTES.fetch(console).fetch(name)
      assert_operator step, :<=, verb_step, "#{name}: the plain line adds #{step} bytes to a game on #{console}, the verb's added #{verb_step}"
      assert_operator line, :<=, verb_line, "#{name}: one more plain line on #{console} adds #{line} bytes, the verb's added #{verb_line}"
    end
  end
end
