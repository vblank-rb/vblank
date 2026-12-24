# frozen_string_literal: true

require "test_helper"

# Every example builds and plays, on every run, as the console that run plays games as, for each
# game that names that console. A few frames only: the question is whether it still goes at all,
# and each example's own test says whether it plays right. It reads every example in, so it
# stays on the main Ractor.
#
# An example in FIVE_CONSOLE_EXAMPLES is held to more: it names every one of FIVE_CONSOLES, which
# every run checks, and it is played longer, with buttons held for part of the way. On every run
# but the interpreter's own that is a build of the game held to the interpreter on every pass.
class TestEveryExamplePlays < Minitest::Test
  runs_on_the_main_ractor!

  FRAMES = 4

  # The consoles an example is brought to. The Game Boy Color is not one: its hardware is too tight
  # for most examples, so an example names it only where it already plays well there.
  FIVE_CONSOLES = %i[gba snes genesis ps1 dos].freeze

  # How long one example is watched, and the buttons held in each stretch of those frames.
  Watch = Data.define(:frames, :held) do
    def buttons(frame) = held.sum([]) { |stretch, keys| stretch.cover?(frame) ? keys : [] }
  end

  # The examples that play on all of FIVE_CONSOLES. To bring one more: name the consoles in its
  # `consoles:` and give it a line here, long enough to see what it animates go round.
  FIVE_CONSOLE_EXAMPLES = {
    # Two turns of the coin, walked up and left and then down and right.
    "animate" => Watch.new(frames: 48, held: { 7..20 => %i[left up], 27..44 => %i[right down] }),
    # The heart walked left over one post and past it, then right over both and past the other.
    "sprite_mover" => Watch.new(frames: 80, held: { 5..27 => %i[left], 31..76 => %i[right] })
  }.freeze

  # Each example's games, by the file's name: a file declares them as it is loaded.
  def self.games_by_example
    Dir[VBlank.root.join("examples/*.rb").to_s].sort.to_h do |path|
      next [File.basename(path, ".rb"), []] unless File.read(path).match?(/VBlank\.game\b/)

      before = VBlank.registered_games.size
      require path
      [File.basename(path, ".rb"), VBlank.registered_games.drop(before)]
    end
  end

  by_example = games_by_example

  # A key that is no example's name would hold nothing to anything.
  define_method(:test_five_console_table_names_examples_that_play_on_all_five) do
    FIVE_CONSOLE_EXAMPLES.each_key do |example|
      games = by_example.fetch(example, [])
      refute_empty games, "#{example} is not the file name of an example with a game"
      games.each do |game|
        assert_empty FIVE_CONSOLES - game.consoles, "#{example} is to name every one of these consoles"
      end
    end
  end

  by_example.each do |example, games|
    watch = FIVE_CONSOLE_EXAMPLES[example]

    games.each_with_index do |game, number|
      define_method(:"test_#{example}_#{number}_plays") do
        console = VBlank::Testing.console
        next unless game.consoles.include?(console)

        player = game_player
        player.input_each_frame { |frame| watch.buttons(frame) } if watch
        assert player.run(game.program(console: console), frames: watch ? watch.frames : FRAMES)
      end
    end
  end
end
