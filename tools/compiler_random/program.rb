# frozen_string_literal: true

module CompilerRandom
  # One program made at random, as Ruby source: `proc do ... end` holding setup and a `game_loop`. A subclass
  # writes #setup and the lines of a pass (#pass), out of #statement, and names what the program is read by
  # (READS), how many passes it plays and the rooms its objects need.
  class Program
    PASSES = 4
    ROOMS = {}.freeze

    def initialize(random)
      @random = random
      @lines = []
      @indent = 0
      @counter = 0
    end

    def reads = self.class::READS
    def passes = self.class::PASSES
    def rooms = self.class::ROOMS

    def source
      line("proc do")
      nested do
        setup
        line("game_loop do")
        nested { pass }
        line("end")
      end
      line("end")
      "#{@lines.join("\n")}\n"
    end

    private

    def rand(range) = @random.rand(range)
    def pick(items) = items.empty? ? nil : items[rand(items.size)]
    def chance(share) = @random.rand < share
    def fresh(stem) = "#{stem}#{@counter += 1}"
    def small = rand(-3..5).to_s
    def line(text) = @lines << "#{' ' * @indent}#{text}"

    def nested
      @indent += 2
      yield
    ensure
      @indent -= 2
    end

    # A few statements of a side of a test or of a loop's body.
    def block(depth, loops)
      nested { rand(1..3).times { statement(depth, loops) } }
    end
  end
end
