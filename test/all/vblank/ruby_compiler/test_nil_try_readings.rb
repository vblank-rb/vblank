# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "tmpdir"

# What trying reads past an Array's end as nil costs in readings, and what a game does where a line
# behind such a read takes no nil.
class TestNilTryReadings < Minitest::Test
  include RubyAnswers

  # A thing drawn as a sprite that carries a number besides where it is.
  TriedWalker = Struct.new(:x, :y, :health) { drawn_as :dot }

  # A `new` of the game's own: it takes a number and makes its thing from others.
  class TriedMaker
    def self.new(_health) = TriedWalker.new(10, 10, 5)
  end

  # An object's `new` that keeps what it is given.
  class TriedFactory
    def initialize = @seen = 0

    def new(health)
      @seen = health
      TriedWalker.new(10, 10, 5)
    end
  end

  # The same, by keyword.
  class TriedKeywordFactory
    def initialize = @seen = 0

    def new(kind:, health:)
      @seen = health
      TriedWalker.new(kind, 10, 5)
    end
  end

  # Each stage reads past an end into a line that takes no nil, and its lines are walked only once
  # the stage before it is built, so the refusals come one reading after another.
  def test_a_refusal_a_stage_costs_one_reading_a_stage
    assert_equal([6, 8, 11], [3, 5, 8].map { |stages| readings_of_staged_game(stages) })
  end

  # The read is asked what it is on the way to a line that takes no nil, two passes on. The line
  # runs only where the read had an item, but the read must still keep its stop: Ruby goes on with
  # nil a pass later, where the game stops.
  def test_a_read_asked_and_then_given_to_a_range_stops
    stops("asked with is_a?", /has no such item/, passes: 6, on: COMPILER) do
      items = [1, 2, 3]
      zs = [1, 2, 3]
      at = sum = keep = ready = 0
      game_loop do
        at += 1
        read = items[at % 5]
        add = zs[at % 3]
        if read.is_a?(Integer) then sum += add else keep = add end
        (0..read).each { |n| sum += n } if ready == 1 && at < 3
        ready = 1
      end
    end
    stops("asked with case", /has no such item/, passes: 6, on: COMPILER) do
      items = [1, 2, 3]
      zs = [1, 2, 3]
      at = sum = keep = ready = 0
      game_loop do
        at += 1
        read = items[at % 5]
        add = zs[at % 3]
        case read
        when Integer then sum += add
        else keep = add
        end
        (0..read).each { |n| sum += n } if ready == 1 && at < 3
        ready = 1
      end
    end
    stops("changed with to_i", /has no such item/, passes: 6, on: COMPILER) do
      items = [1, 2, 3]
      at = sum = ready = 0
      game_loop do
        at += 1
        read = items[at % 5]
        sum += read.to_i
        (0..read).each { |n| sum += n } if ready == 1 && at < 3
        ready = 1
      end
    end
  end

  # A line that takes the read where it has an item and where it has none is not built, whichever
  # reading meets it.
  def test_a_read_that_keeps_its_stop_is_still_refused_where_it_may_be_nil_on_its_own
    refused("a Range after a fallback", /may be nil/) do
      items = [1, 2, 3]
      at = sum = ready = 0
      game_loop do
        at += 1
        read = items[at % 5]
        sum += read || 1
        (0..read).each { |n| sum += n } if ready == 1 && at < 3
        ready = 1
      end
    end
  end

  # A drawn field takes no nil, but a read kept in a name can be tested before it goes into one, and
  # is still tried as nil: walkers are added on the passes whose read has an item.
  def test_a_read_tested_before_it_goes_into_a_drawn_field_still_gives_nil
    game = VBlank.game("NILS", consoles: [game_console]) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      health = [3, 1, 2]
      walkers = Array.new(capacity: 8)
      at = added = 0
      game_loop do
        at += 1
        read = health[at % 5]
        walkers << TriedWalker.new(10, 10, read) unless read.nil?
        added = walkers.size
      end
    end
    run = game_player.run(game.program(console: game_console, variant: VBlank::Testing.variant), frames: 8)

    assert_equal 5, run[:added]
  end

  # A read written straight into a drawn field is not tried as nil, and past the end the game still
  # stops, in the words it had when the read was tried first.
  def test_a_read_past_the_end_written_into_a_drawn_field_stops
    words = "The Array `health` has no such item, so `[]` gives nil in Ruby, and the game uses it as a number. " \
            "To fix this, test the answer for nil before you use it, or compare the place with `size` before this line."
    stops("into a drawn field", Regexp.new(Regexp.escape(words)), passes: 3, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      health = [3, 1, 2]
      walkers = Array.new(capacity: 8)
      at = 0
      game_loop do
        at += 1
        walkers << TriedWalker.new(10, 10, health[at % 5])
      end
    end
  end

  # Only Struct's own `new` puts what it is given into fields. A `new` of the game's own takes a
  # read past an end as any method does.
  def test_a_read_given_to_a_new_of_the_games_own_does_not_stop
    agrees("a class's new", reads: [:out], passes: 6) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      health = [3, 1, 2]
      walkers = Array.new(capacity: 16)
      at = out = 0
      game_loop do
        at += 1
        walkers << TriedMaker.new(health[at % 5])
        out = walkers.size
      end
    end
    agrees("an object's new", reads: [:out], passes: 6) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      health = [3, 1, 2]
      walkers = Array.new(capacity: 16)
      maker = TriedFactory.new
      at = out = 0
      game_loop do
        at += 1
        walkers << maker.new(health[at % 5])
        out = walkers.size
      end
    end
    agrees("an object's new, by keyword", reads: [:out], passes: 6) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      health = [3, 1, 2]
      walkers = Array.new(capacity: 16)
      maker = TriedKeywordFactory.new
      at = out = 0
      game_loop do
        at += 1
        walkers << maker.new(kind: 1, health: health[at % 5])
        out = walkers.size
      end
    end
  end

  # Ruby keeps the last of a keyword written twice, so the read before it goes into no field.
  def test_a_read_under_a_keyword_written_again_does_not_stop
    agrees("a keyword twice", reads: [:out], passes: 6) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      health = [3, 1, 2]
      walkers = Array.new(capacity: 16)
      at = out = 0
      game_loop do
        at += 1
        walkers << TriedWalker.new(x: 10, y: 10, health: health[at % 5], health: 4)
        out = walkers.size
      end
    end
  end

  # A game of +stages+ reads, each walked once the one before it is built.
  private def readings_of_staged_game(stages)
    Dir.mktmpdir("nil_try_readings") do |folder|
      path = File.join(folder, "staged_#{stages}.rb")
      File.write(path, staged_source(stages))
      game = eval(File.read(path), binding, path) # rubocop:disable Security/Eval
      builds = RubyAnswers::Builds.new
      built_program(:compiled) do
        builds << :built
        instance_exec(&game)
      end
      builds.count
    end
  end

  private def staged_source(stages)
    lines = ["proc do", "items = [1, 2, 3]", "at = sum = 0"]
    lines << (0..stages).map { |stage| "r#{stage} = v#{stage} = 0" }.join("\n")
    lines << "game_loop do\nat += 1"
    stages.downto(0) do |stage|
      lines << "if r#{stage} == 1" if stage.positive?
      lines << "w#{stage} = items[(at + #{stage}) % 5]"
      lines << "(0..w#{stage}).each { |n| sum += n } if at < 0"
      lines << "r#{stage + 1} = 1" if stage < stages
      lines << "end" if stage.positive?
    end
    [*lines, "end", "end"].join("\n")
  end
end
