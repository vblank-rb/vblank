# frozen_string_literal: true

# A number held to one end, its other the farthest a whole number reaches, as the plain Ruby
# compiler builds `x.clamp(..5)` and `[x, 5].min`: what each console's cartridge spends on it,
# against the same number held to two ends and held to none. One end is one compare, so it costs
# less than two ends and more than none (IR::Backends::ClampEnds). The budget is that relation,
# since no console's own game holds a number to an end that holds nothing back.
module ClampEndCostGames
  HIGHEST = VBlank::IR::Int32::MAX
  LOWEST = VBlank::IR::Int32::MIN

  # What a game holding a number between +low+ and +high+ costs as +console+'s cartridge: the
  # bytes that are not the cartridge's padding.
  def self.cost(console, low, high)
    size_of VBlank.build("CLAMPS", console: console, out: StringIO.new, err: StringIO.new) {
      x = var :x, 0
      m = var :m, 0
      game_loop do
        x += 3
        m = x.clamp(low, high)
        wait_vblank
      end
    }
  end

  # The same game with the number not held.
  def self.cost_unheld(console)
    size_of VBlank.build("CLAMPS", console: console, out: StringIO.new, err: StringIO.new) {
      x = var :x, 0
      m = var :m, 0
      game_loop do
        x += 3
        m = x
        wait_vblank
      end
    }
  end

  def self.size_of(rom)
    bytes = rom.respond_to?(:bytes) ? rom.bytes : rom.buffer
    bytes.each_byte.count { |byte| !byte.zero? && byte != 0xFF }
  end

  # Asserts the one-end clamps cost between none and two ends on +console+. Each is held against
  # two ends one step in from it, so the number held reaches as far either way, and a console that
  # keeps a number in a byte or two where it can (Backends::NumberRanges) keeps both alike.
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
