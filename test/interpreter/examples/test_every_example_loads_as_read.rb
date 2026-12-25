# frozen_string_literal: true

require "test_helper"
require "support/shareable_constants"

# Every example, loaded from what another Ractor read (VBlank::Cartridge::SharedReads), plays as the
# read game does: the same picture and the same numbers after some frames. The Ractor that loads it
# never read the game, so nothing a read leaves behind in a Ractor stands in for the copy.
class TestEveryExampleLoadsAsRead < Minitest::Test
  # An example whose game block reads what is around it can only be read on the main Ractor.
  runs_on_the_main_ractor!

  FRAMES = 30

  # The first game each example file declares, by the file's name.
  def self.games_by_example
    declaring = Dir[VBlank.root.join("examples/*.rb").to_s].sort.select do |path|
      File.foreach(path).any? { |line| line.match?(/\A[^#]*\bVBlank\.game\b/) }
    end
    declaring.to_h do |path|
      ShareableConstants.require_file(path)
      [File.basename(path, ".rb"), VBlank.registered_games.find { |game| File.identical?(game.declared_in, path) }]
    end
  end

  def self.played(program)
    run = VBlank::IR::Backends::Reference.new.run(program, frames: FRAMES)
    screen = run.screen
    pixels = Array.new(screen.height) { |y| Array.new(screen.width) { |x| screen.pixel(x, y) } }
    [pixels, run.vars.to_h { |name, value| [name.to_s, value] }]
  end

  games_by_example.each do |example, game|
    next unless game

    define_method(:"test_#{example}_loads_as_read") do
      reads = VBlank::Cartridge::SharedReads.new
      begin
        console = game.consoles.include?(:gba) ? :gba : game.consoles.first
        read = reads.fetch(example) do
          game.checked_program(err: nil, console: console, for_computer: false, on_read: ->(_read) {})
        end

        copied = Ractor.new(reads, example) do |shared, key|
          TestEveryExampleLoadsAsRead.played(shared.fetch(key) { raise "no copy of #{key} was stored" })
        end.value

        assert_equal TestEveryExampleLoadsAsRead.played(read), copied
      ensure
        reads.remove
      end
    end
  end
end
