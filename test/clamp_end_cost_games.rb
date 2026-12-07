# frozen_string_literal: true

# A number held to one end, its other the farthest a whole number reaches, as the plain Ruby
# compiler builds `x.clamp(..5)` and `[x, 5].min`: what each console's cartridge spends on each
# such line, against the same number held to two ends and held to none. One end is one compare,
# so a line of it costs less than one of two ends and more than one of none
# (IR::Backends::ClampEnds). The budget is that relation, since no console's own game holds a
# number to an end that holds nothing back.
#
# A line's cost is what a second line adds to a game of one: a routine a console's runtime
# carries for the first use (the Color's rt_clamp32_floor) is paid once, not per line.
module ClampEndCostGames
  HIGHEST = VBlank::IR::Int32::MAX
  LOWEST = VBlank::IR::Int32::MIN

  # What one more line holding a number between +low+ and +high+ costs as +console+'s cartridge.
  def self.cost(console, low, high) = line_cost(console) { |x| x.clamp(low, high) }

  # What one more line costs with the number not held.
  def self.cost_unheld(console) = line_cost(console) { |x| x }

  def self.line_cost(console, &line) = size_of(game(console, 2, &line)) - size_of(game(console, 1, &line))

  # A game adding +line+'s answer to a number +lines+ times a pass.
  def self.game(console, lines, &line)
    VBlank.build("CLAMPS", console: console, out: StringIO.new, err: StringIO.new) do
      x = var :x, 0
      m = var :m, 0
      game_loop do
        x += 3
        lines.times { m += line.call(x) }
        wait_vblank
      end
    end
  end

  # The bytes of +rom+ that are not the cartridge's padding.
  def self.size_of(rom)
    bytes = rom.respond_to?(:bytes) ? rom.bytes : rom.buffer
    bytes.each_byte.count { |byte| !byte.zero? && byte != 0xFF }
  end

  # Asserts a line of a one-end clamp costs between none and two ends on +console+. Each is held
  # against two ends one step in from it, so the number held reaches as far either way, and a
  # console that keeps a number in a byte or two where it can (Backends::NumberRanges) keeps both
  # alike.
  def assert_one_end_is_one_compare(console)
    none = ClampEndCostGames.cost_unheld(console)
    [[[LOWEST, 5], [LOWEST + 1, 5]], [[-7, HIGHEST], [-7, HIGHEST - 1]]].each do |(low, high), two_ends|
      one = ClampEndCostGames.cost(console, low, high)
      both = ClampEndCostGames.cost(console, *two_ends)
      assert_operator one, :<, both, "clamp(#{low}, #{high}) on #{console}: one end costs less than two"
      assert_operator one, :>, none, "clamp(#{low}, #{high}) on #{console}: one end still holds the number"
    end
  end
end
