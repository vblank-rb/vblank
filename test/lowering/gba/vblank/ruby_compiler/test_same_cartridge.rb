# frozen_string_literal: true

require "test_helper"
require "running_child"

# The same source makes the same cartridge on every build. Setup runs as Ruby, so a method of the
# game's own that it calls draws with Ruby's `rand`, `sample` and `shuffle`, which differ from one
# process to the next unless the build starts them from one seed.
class TestSameCartridge < Minitest::Test
  include RunningChild

  GAME = <<~RUBY
    require "vblank"
    require "digest"
    require "stringio"

    class Walker
      attr_accessor :kind, :other, :pick, :first

      def initialize = start

      def start
        @kind = rand(0..1000)
        @other = Kernel.rand(1000) + Random.rand(1000)
        @pick = [1, 2, 3, 4, 5, 6, 7, 8].sample
        @first = (1..50).to_a.shuffle.first
      end
    end

    game = VBlank.game("WALKERS", consoles: %i[gba]) do
      walkers = [Walker.new, Walker.new]
      at = out = 0
      game_loop do
        at = (at + 1) % 2
        walkers[at].kind += 1
        walker = walkers[at]
        out = walker.kind + walker.other + walker.pick + walker.first
        fill_rect out % 200, 10, 2, 2, :white
      end
    end
    rom = game.build_rom(console: :gba, from_cache: false, out: StringIO.new, err: StringIO.new)
    puts Digest::SHA256.hexdigest(rom.buffer.to_s)
  RUBY

  def test_two_processes_build_the_same_cartridge_where_setup_draws_with_ruby
    built = Array.new(3) { ruby_within(300, GAME).lines.last }

    assert_equal 1, built.uniq.size, "the cartridges differ: #{built.join}"
  end

  # A build leaves Ruby's numbers going: no draw of the program that builds comes round again, and
  # the same seed before the same steps gives the same draws.
  def test_the_numbers_of_the_program_that_builds_go_on_after_a_build
    before = Kernel.srand
    drawn = Array.new(2) { draws_round_two_builds(seed: 4321) }

    assert_equal 3, drawn.first.uniq.size, "a draw came round again: #{drawn.first}"
    assert_equal drawn.first, drawn.last
  ensure
    Kernel.srand(before)
  end

  private def draws_round_two_builds(seed:)
    Kernel.srand(seed)
    Array.new(3) do |at|
      build_a_small_game unless at.zero?
      rand(1_000_000)
    end
  end

  private def build_a_small_game
    VBlank.build("SEEDED", console: :gba, out: StringIO.new, err: StringIO.new) do
      at = 0
      game_loop { fill_rect at += 1, 10, 2, 2, :white }
    end
  end
end
