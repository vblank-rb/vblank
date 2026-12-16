# frozen_string_literal: true

# What each console's cartridge spends on a number changed by plain assignment (`x = x.clamp(0, 9)`,
# `dx = -dx`) against the verb that changed a game's `var` in place (`x.clamp!(0, 9)`, `dx.flip!`).
# Game code writes the plain line, so a line of it must cost no more than the verb's line did. A
# line's cost is what a second copy of it adds to a game of one, so a routine a console's runtime
# carries for the first use (the Color's rt_clamp16_outside, which makes the plain clamp's common
# case quicker than the verb's) is paid once and not counted per line. Each game is written out in
# full because the compiler reads a game's own lines.
module PlainAssignmentCostGames
  # The one line that costs more as plain assignment, and by how much. The Color tests a plain clamp
  # against its two ends in the code beside it and calls the runtime's clamp only outside
  # them, which is one byte more a line and quicker on every pass where the number is in range; the
  # verb called the runtime's clamp on every pass. That is not a loosening to widen: another byte
  # on this line, or a byte on any other, fails.
  DEARER_BY = { [:gbc, "clamp!"] => 1 }.freeze

  NAMES = %w[clamp! flip! abs! negate_abs! increase! decrease! store! approach! bounce!].freeze

  # Each game that changes a `var` with a verb, the step written once, built as +console+.
  def self.verb_games(console)
    out = { out: StringIO.new, err: StringIO.new }
    {
      "clamp!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          x.clamp!(0, 100)
          wait_vblank
        end
      end,
      "flip!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          dx.flip!
          wait_vblank
        end
      end,
      "abs!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          dx.abs!
          wait_vblank
        end
      end,
      "negate_abs!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          dx.negate_abs!
          wait_vblank
        end
      end,
      "increase!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          x.increase!(3)
          wait_vblank
        end
      end,
      "decrease!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          x.decrease!(3)
          wait_vblank
        end
      end,
      "store!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          x.store!(7)
          wait_vblank
        end
      end,
      "approach!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          x.approach!(40, 2)
          wait_vblank
        end
      end,
      "bounce!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          x.bounce!(dx, 0..100)
          wait_vblank
        end
      end
    }
  end

  # Each game that changes a `var` with a verb, the step written twice, built as +console+.
  def self.verb_games_twice(console)
    out = { out: StringIO.new, err: StringIO.new }
    {
      "clamp!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          x.clamp!(0, 100)
          x.clamp!(0, 100)
          wait_vblank
        end
      end,
      "flip!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          dx.flip!
          dx.flip!
          wait_vblank
        end
      end,
      "abs!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          dx.abs!
          dx.abs!
          wait_vblank
        end
      end,
      "negate_abs!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          dx.negate_abs!
          dx.negate_abs!
          wait_vblank
        end
      end,
      "increase!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          x.increase!(3)
          x.increase!(3)
          wait_vblank
        end
      end,
      "decrease!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          x.decrease!(3)
          x.decrease!(3)
          wait_vblank
        end
      end,
      "store!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          x.store!(7)
          x.store!(7)
          wait_vblank
        end
      end,
      "approach!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          x.approach!(40, 2)
          x.approach!(40, 2)
          wait_vblank
        end
      end,
      "bounce!" => VBlank.build("VERBS", console: console, **out) do
        x = var :x, 0
        dx = var :dx, 2
        game_loop do
          dx.store!(1) if pressed(:a)
          x += dx
          x.bounce!(dx, 0..100)
          x.bounce!(dx, 0..100)
          wait_vblank
        end
      end
    }
  end

  # Each game that changes plain numbers by assignment, the step written once, built as +console+.
  def self.plain_games(console)
    out = { out: StringIO.new, err: StringIO.new }
    {
      "clamp!" => VBlank.build("PLAIN", console: console, **out) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          x = x.clamp(0, 100)
          wait_vblank
        end
      end,
      "flip!" => VBlank.build("PLAIN", console: console, **out) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          dx = -dx
          wait_vblank
        end
      end,
      "abs!" => VBlank.build("PLAIN", console: console, **out) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          dx = dx.abs
          wait_vblank
        end
      end,
      "negate_abs!" => VBlank.build("PLAIN", console: console, **out) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          dx = -dx.abs
          wait_vblank
        end
      end,
      "increase!" => VBlank.build("PLAIN", console: console, **out) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          x += 3
          wait_vblank
        end
      end,
      "decrease!" => VBlank.build("PLAIN", console: console, **out) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          x -= 3
          wait_vblank
        end
      end,
      "store!" => VBlank.build("PLAIN", console: console, **out) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          x = 7
          wait_vblank
        end
      end,
      "approach!" => VBlank.build("PLAIN", console: console, **out) do
        x = 0
        dx = 2
        game_loop do
          dx = 1 if pressed(:a)
          x += dx
          x += (40 - x).clamp(-2, 2)
          wait_vblank
        end
      end,
      "bounce!" => VBlank.build("PLAIN", console: console, **out) do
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
    out = { out: StringIO.new, err: StringIO.new }
    {
      "clamp!" => VBlank.build("PLAIN", console: console, **out) do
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
      "flip!" => VBlank.build("PLAIN", console: console, **out) do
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
      "abs!" => VBlank.build("PLAIN", console: console, **out) do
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
      "negate_abs!" => VBlank.build("PLAIN", console: console, **out) do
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
      "increase!" => VBlank.build("PLAIN", console: console, **out) do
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
      "decrease!" => VBlank.build("PLAIN", console: console, **out) do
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
      "store!" => VBlank.build("PLAIN", console: console, **out) do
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
      "approach!" => VBlank.build("PLAIN", console: console, **out) do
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
      "bounce!" => VBlank.build("PLAIN", console: console, **out) do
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

  # What one more line of each step costs on +console+, as the verb and as plain assignment.
  def self.line_costs(console)
    once = [verb_games(console), plain_games(console)]
    twice = [verb_games_twice(console), plain_games_twice(console)]
    NAMES.to_h do |name|
      verb, plain = once.zip(twice).map { |one, two| size_of(two.fetch(name)) - size_of(one.fetch(name)) }
      [name, [verb, plain]]
    end
  end

  # Asserts each plain spelling's line costs no more than its verb's on +console+.
  def assert_plain_assignments_cost_no_more(console)
    dearer = PlainAssignmentCostGames::DEARER_BY
    PlainAssignmentCostGames.line_costs(console).each do |name, (verb, plain)|
      assert_operator plain, :<=, verb + dearer.fetch([console, name], 0), "#{name}'s plain line on #{console} costs #{plain} bytes, the verb's #{verb}"
    end
  end
end
