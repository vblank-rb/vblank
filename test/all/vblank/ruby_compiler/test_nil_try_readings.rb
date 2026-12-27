# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "tmpdir"

# What trying reads past an Array's end as nil costs in readings, and what a game does where a line
# behind such a read takes no nil.
class TestNilTryReadings < Minitest::Test
  include RubyAnswers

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
