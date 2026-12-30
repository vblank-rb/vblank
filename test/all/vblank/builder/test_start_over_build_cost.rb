# frozen_string_literal: true

require "test_helper"
require "open3"

# What the routine `start_over` calls costs a build in work, counted in nodes visited and never
# seconds (see "A speed check counts work" in .claude/rules/testing.md). The routine asks of each
# number and list it puts back what setup left in it and whether play changes it. Going over the
# game's lines once for each name, with each screen line of setup asking the whole program what it
# shows, made the visits grow with the names times the program, and a big port spent most of its
# build there.
#
# A `start_over` line of setup has a routine of its own, and setup is gathered once for them all:
# gathering it for each made the visits grow with those lines times the program.
#
# The game has a scene, numbers and lists put back, and screen lines in setup. It is built in a Ruby
# of its own, where the count is put on the nodes' methods without reaching another test.
class TestStartOverBuildCost < Minitest::Test
  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s

  # Builds the game once for each `names,setups` pair given (so many numbers and lists put back, and
  # so many `start_over` lines of setup), and prints for each the nodes visited while the
  # start_over routines were built and the nodes of the program.
  COUNT_VISITS = <<~'SCRIPT'
    require "vblank"
    require "tempfile"

    module Visits
      class << self
        attr_accessor :count, :counting

        def note = (self.count += 1 if counting)
      end

      module OnNodes
        def each(&block)
          Visits.note if block
          super
        end

        private

        def walk_tree_afresh(&block)
          Visits.note
          super
        end
      end

      module OnBuilder
        private

        def emit_start_over(...) = counting { super }
        def emit_setup_start_over(...) = counting { super }

        def counting
          Visits.counting = true
          yield
        ensure
          Visits.counting = false
        end
      end
    end

    VBlank::IR::Node.prepend(Visits::OnNodes)
    VBlank::Builder.prepend(Visits::OnBuilder)

    ARGV.map { |pair| pair.split(",").map { Integer(_1) } }.each do |names, setups|
      lines = ->(&line) { Array.new(names, &line).join("\n") }
      file = Tempfile.new(["start_over_cost", ".rb"])
      file.write(<<~GAME)
        VBlank.game("COST", consoles: %i[gba]) do
          screen :tiled
          #{"screen :tiled\n" * 8}
          part :play
          #{lines.call { "number_#{_1} = rand(1..6)" }}
          #{lines.call { "list_#{_1} = [1, 2]" }}
          #{"start_over :play\n" * setups}
          scene(:level) do
            screen :tiled
            #{lines.call { "number_#{_1} += 1" }}
            #{lines.call { "list_#{_1}[0] += 1" }}
            start_over :play if pressed(:a)
          end
          mode = :level
          game_loop { call mode }
        end
      GAME
      file.close
      load file.path
      Visits.count = 0
      program = VBlank.registered_games.last.program
      puts "#{Visits.count} #{program.walk.count}"
    end
  SCRIPT

  # The visits the routines make for each node of the program, however many names it puts back:
  # about one for each question it asks of every line. Going over setup again for each name makes
  # it thousands.
  VISITS_PER_NODE_AT_MOST = 14

  def test_building_start_over_visits_the_program_a_few_times_however_many_names_it_puts_back
    assert_visits_a_few_times_each("16,0", "64,0")
  end

  # Setup is gathered once for the first such line, and the 31 after it add next to nothing.
  # Gathering it for each walked the program again for each, sixteen times the visits.
  def test_building_more_start_overs_of_setup_walks_setup_no_more
    one, many = visits_and_nodes("64,1", "64,32").map(&:first)

    assert_operator one, :>, 0
    assert_operator many, :<=, one * 1.25
  end

  private def visits_and_nodes(*games)
    output, status = Open3.capture2e({ "VBLANK_PARALLEL" => "0" }, RUBY, "-I", LIB, "-e", COUNT_VISITS, *games)

    assert_predicate status, :success?, output
    output.lines.last(games.size).map { |line| line.split.map(&:to_i) }
  end

  private def assert_visits_a_few_times_each(*games)
    visits_and_nodes(*games).each do |visits, nodes|
      assert_operator visits, :>=, nodes, "the count is not on the walks a build makes any more"
      assert_operator visits, :<=, VISITS_PER_NODE_AT_MOST * nodes
    end
  end
end
