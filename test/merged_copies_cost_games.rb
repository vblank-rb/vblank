# frozen_string_literal: true

require "stringio"

# Games whose copied methods are made one (IR::CopiedRoutines), for each console's own cost test.
# The build decides by an estimate (IR::PassEstimate), which counts each node of a line as the same
# work. Here the same game is played with its copies made one and with each kept, and the pass is
# measured: it may get longer by LONGER_FOR_SMALLER of what the program gets smaller by, and no
# more.
module MergedCopiesCostGames
  # Long methods handed a number that they read in different ways.
  class Counter
    attr_reader :found

    def initialize
      @cells = Array.new(40) { |i| i % 3 }
      @found = @a = @b = @c = @d = 0
      @e = 1
    end

    def stir(turn)
      @cells[turn % 40] = turn % 3
      @e = (@e + 1) & 7
    end

    # Reads the number once, in a method longer than the others.
    def read_once(number)
      mix
      stir_again
      mix
      stir_again
      mix
      @found = (@found + @a + number) & 0xFFF
    end

    # Reads the number twice: once added in, once compared with a number that gets big.
    def read_twice(number)
      mix
      stir_again
      @found = (@found + @a + number) & 0xFFF
      @found += 1 if @found == number
    end

    # Compares a number that gets big with it four times.
    def compared(number)
      mix
      stir_again
      @a = 0 if @found == number
      @a = 1 if @found < number
      @a = 2 if number > @found
      @a = 3 if @found == number
      @found = (@found + @a + number) & 0xFFF
    end

    # Hands it on, and looks at a cell that it names.
    def handed_on(number)
      mix
      stir_again
      look(number)
      look(number + 1)
      @found &= 0xFFF
    end

    private

    def look(number)
      @found += 1 if @cells[number] == 0
      @a = (@a + @d) & 0xFF
      @b = (@b + @c) & 0xFF
      @c = (@c ^ @a) & 0xFF
      @a += 1 if @b > 100
      @b += 1 if @c > 90
      @a &= 0xFF
    end

    def mix
      @a = (@a + @e) & 0xFF
      @b = (@b + @a) & 0xFF
      @c = (@c ^ @b) & 0xFF
      @d = (@d + @c + 1) & 0xFF
      @a += 1 if @b > 100
      @b += 1 if @c > 90
      @c += 1 if @d > 80
      @d += 1 if @a > 70
    end

    def stir_again
      @a = (@a + @d) & 0xFF
      @b = (@b + @c) & 0xFF
      @c = (@c ^ @a) & 0xFF
      @d = (@d + @b + 1) & 0xFF
    end
  end

  # Levels that each count with four numbers of their own, one level at a time.
  class Levels
    attr_reader :found

    def initialize
      @cells = Array.new(260) { |i| (i * 37) + 5 }
      @found = @at = @sum = 0
    end

    def stir(turn) = @cells[turn % 260] = turn & 1023

    def play(level)
      case level
      when 0 then count(3) + count(63) + count(123) + count(183)
      when 1 then count(4) + count(64) + count(124) + count(184)
      when 2 then count(5) + count(65) + count(125) + count(185)
      when 3 then count(6) + count(66) + count(126) + count(186)
      when 4 then count(7) + count(67) + count(127) + count(187)
      when 5 then count(8) + count(68) + count(128) + count(188)
      when 6 then count(9) + count(69) + count(129) + count(189)
      when 7 then count(10) + count(70) + count(130) + count(190)
      when 8 then count(11) + count(71) + count(131) + count(191)
      when 9 then count(12) + count(72) + count(132) + count(192)
      end
    end

    private

    # Reads its number in every round of a loop, and is long enough that the copies for all levels
    # are too big together for the Advance's quick memory. The four of one level are not.
    def count(number)
      200.times do |i|
        @found = (@found + @cells[number]) & 0x3FFF
        @at = (@at + i) & 127
        @sum = (@sum ^ @at) & 127
      end
      @cells[1] = 3 if @found == 71
      @cells[2] = 9 if @found == 72
      @cells[3] += 1 if @found == 73 && @at > 4
      @sum += 1 if @cells[4] == 3
      @cells[5] = @found & 255 if @found == 81
      @cells[6] = @found & 255 if @found == 82
      @cells[7] = 9 if @found == 88
      @cells[8] += 1 if @found == 89 && @at > 4
      @sum += 1 if @cells[9] == 3
      @cells[10] = @found & 255 if @found == 91
      @cells[11] = 3 if @found == 171
      @cells[12] = 9 if @found == 172
      @cells[13] += 1 if @found == 173 && @at > 4
      @sum += 1 if @cells[14] == 3
      @cells[15] = @found & 255 if @found == 181
      @cells[16] = @found & 255 if @found == 182
      @cells[17] = 9 if @found == 188
      @cells[18] += 1 if @found == 189 && @at > 4
      @sum += 1 if @cells[19] == 3
      @cells[20] = @found & 255 if @found == 191
      @found
    end
  end

  # Counts in a loop that goes round as often as a variable says, a hundred times or so.
  class Waiter
    attr_reader :found

    def initialize
      @found = @a = @b = @c = @d = @far = 0
      @e = 1
      @rounds = 100
    end

    def stir(turn)
      @rounds = 100 + (turn & 1)
      @e = (@e + 1) & 7
      @far = (@far + 70_001) & 0xFFFFFF
    end

    def wait(number)
      @a = (@a + @e) & 0xFF
      @b = (@b + @a) & 0xFF
      @c = (@c ^ @b) & 0xFF
      @d = (@d + @c + 1) & 0xFF
      @a += 1 if @b > 100
      @b += 1 if @c > 90
      @c += 1 if @d > 80
      @d += 1 if @a > 70
      @a = (@a + @d) & 0xFF
      @b = (@b + @c) & 0xFF
      @c = (@c ^ @a) & 0xFF
      @d = (@d + @b + 1) & 0xFF
      @rounds.times { @far += 1 if @far == number }
      @found = (@found + @a) & 0xFFF
    end
  end

  # The copies of each method.
  COPIES = 12

  GAMES = {
    nothing: proc do
      counter = Counter.new
      turn = found = 0
      game_loop do
        turn += 1
        counter.stir(turn)
        found = counter.found
      end
    end,
    read_once: proc do
      counter = Counter.new
      turn = found = 0
      game_loop do
        turn += 1
        counter.stir(turn)
        COPIES.times { |i| counter.read_once(i + 5) }
        found = counter.found
      end
    end,
    read_twice: proc do
      counter = Counter.new
      turn = found = 0
      game_loop do
        turn += 1
        counter.stir(turn)
        COPIES.times { |i| counter.read_twice(i + 5) }
        found = counter.found
      end
    end,
    compared: proc do
      counter = Counter.new
      turn = found = 0
      game_loop do
        turn += 1
        counter.stir(turn)
        COPIES.times { |i| counter.compared(i + 5) }
        found = counter.found
      end
    end,
    handed_on: proc do
      counter = Counter.new
      turn = found = 0
      game_loop do
        turn += 1
        counter.stir(turn)
        COPIES.times { |i| counter.handed_on(i + 5) }
        found = counter.found
      end
    end,
    one_level_a_pass: proc do
      levels = Levels.new
      level = 5
      turn = found = 0
      game_loop do
        turn += 1
        level = 7 if pressed(:a)
        levels.stir(turn)
        levels.play(level)
        found = levels.found
      end
    end,
    many_unknown_rounds: proc do
      waiter = Waiter.new
      turn = found = 0
      game_loop do
        turn += 1
        waiter.stir(turn)
        COPIES.times { |i| waiter.wait(i + 5) }
        found = waiter.found
      end
    end
  }.freeze

  def assert_merged_copies_keep_to_their_length(console, name)
    merged = cartridge(console, name)
    apart = cartridge(console, name, shortcuts: VBlank::RubyCompiler::Shortcuts.without(:copied_routines_merged))
    nothing = awake_share(cartridge(console, :nothing))
    longer = ((awake_share(merged) - nothing) / (awake_share(apart) - nothing)) - 1
    smaller = 1 - merged.source_program.walk.count.fdiv(apart.source_program.walk.count)
    allowed = VBlank::IR::CopiedRoutines::LONGER_FOR_SMALLER * smaller

    assert_operator routines(merged), :<, routines(apart), "the copies are made one"
    assert_operator longer, :<=, allowed,
                    "#{(100 * longer).round(1)}% longer for #{(100 * smaller).round}% smaller"
  end

  def assert_copies_stay_apart(console, name)
    apart = cartridge(console, name, shortcuts: VBlank::RubyCompiler::Shortcuts.without(:copied_routines_merged))

    assert_equal routines(apart), routines(cartridge(console, name))
  end

  private

  def routines(rom) = rom.source_program.children.count { |node| node.kind == :func }

  def cartridge(console, name, shortcuts: VBlank::RubyCompiler::Shortcuts.default)
    block = VBlank::RubyCompiler.game_block(GAMES.fetch(name), VBlank::RubyCompiler::Settings.new(shortcuts: shortcuts))
    VBlank.build("MERGED", console: console, out: StringIO.new, err: StringIO.new, &block)
  end

  # The part of the time that the console works.
  def awake_share(rom) = 1 - rom.profile(out: StringIO.new, settle: 10, frames: 30).idle_share
end
