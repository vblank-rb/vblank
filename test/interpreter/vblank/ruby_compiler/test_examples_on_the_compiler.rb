# frozen_string_literal: true

require "test_helper"
require "etc"
require "json"
require "open3"
require "rbconfig"

# Each example builds on the plain Ruby compiler and plays as it does on today's front end, or is on
# the list of those that do not build yet, with what stops it. The list fails when it is out of date
# either way, so it only gets shorter. An example on no list whose pictures or sounds differ fails.
#
# No example is changed for this: VBLANK_PLAIN_RUBY names the front end (VBlank.plain_ruby_front_end)
# of the Rubies that build and play them (test/support/examples_played_run.rb).
#
# It is here, not in test/all/: whether a game builds and what the interpreter makes of it is one
# answer, which no other run's player changes. `rake test:compiler` plays it too.
class TestExamplesOnTheCompiler < Minitest::Test
  runs_on_the_main_ractor!

  # The examples that do not build, each with the first thing that stops it, as the build gives it
  # with the line's number left out.
  NOT_BUILT = {
    breakout: "breakout.rb: A block given to `bounce!` cannot run on the console yet.",
    buffered_bounce: "buffered_bounce.rb: `[]` on Hash cannot run on the console yet.",
    cave: "cave.rb: `iris_out` cannot run on the console yet.",
    chip_band: "chip_band.rb: `fade_music_out` cannot run on the console yet.",
    clock: "redraw_on_change.rb: `changed`, a method today's front end made for a file loaded with `VBlank.require_game_file`, cannot run on the console yet.",
    corridor: "corridor.rb: A block given to `inside` cannot run on the console yet.",
    dive: "Call draw_text once, above your game_loop. Do not call it inside the loop. On a tiled screen, the console redraws the text every frame (like a sprite). You declare it once and it stays. If it shows a value that changes, pass the variable and it updates itself.",
    everywhere: "everywhere.rb: A block given to `bounce!` cannot run on the console yet.",
    floating_digits: "floating_digits.rb: `[]` on Hash cannot run on the console yet.",
    grid_cursor: "grid_cursor.rb: `proc` cannot run on the console yet.",
    hero: "save_data :file was asked to keep 120. A record keeps the game's own state: a number the game changes, an Array the game changes, or an Array of Structs. To fix this, give it one of those.",
    jukebox: "jukebox.rb: `menu` cannot run on the console yet.",
    lake: "lake.rb: `x=` on VBlank::DSL::HardwareSprite cannot run on the console yet.",
    lit_corridor: "lit_corridor.rb: `*` of a whole number the game works out and a fraction, which Ruby answers as a fraction, cannot run on the console yet.",
    meadow: "meadow.rb: `pixelate_out` cannot run on the console yet.",
    pacman: "pacman.rb: `min` on Range cannot run on the console yet.",
    piano: "piano.rb: `[]` on Hash cannot run on the console yet.",
    pong: "pong.rb: `flip!` on Integer cannot run on the console yet.",
    pong_gbc: "pong_gbc.rb: `flip!` on Integer cannot run on the console yet.",
    raycaster: "raycaster.rb: `*` of a whole number the game works out and a fraction, which Ruby answers as a fraction, cannot run on the console yet.",
    shmup: "shmup.rb: A block given to `layer` cannot run on the console yet.",
    snake: "can't use nil as a value — expected a whole number, a variable name (a Symbol), or a value expression",
    sparks: "sparks.rb: A Sparks::Spark made as the game plays, handed to `<<`, cannot run on the console yet.",
    tower: "tower.rb: `[]` on Hash cannot run on the console yet.",
    two_rooms: "two_rooms.rb: A block given to `map` cannot run on the console yet.",
    wanderers: "wanderers.rb: `each` on Array cannot run on the console yet."
  }.transform_keys(&:to_s).freeze

  EXAMPLES = Dir[VBlank.root.join("examples/*.rb").to_s].sort
                .select { |path| File.read(path).match?(/VBlank\.game\b/) }.map { |path| File.basename(path, ".rb") }.freeze

  # How many examples one Ruby is given: starting one costs about what building an example does.
  BATCH = 3

  class << self
    # Each example's games on the compiler, and those of the ones that build on today's front end.
    def compiled = @compiled ||= played(:compiled, EXAMPLES)
    def rewritten = @rewritten ||= played(:rewritten, EXAMPLES.reject { |example| stopped(example) })

    # What stopped the first game of +example+ that does not build, with its line's number, or nil.
    def stopped(example) = compiled.fetch(example).filter_map { |game| game["stopped"] }.first

    private

    def played(front_end, examples)
      batches = Queue.new
      examples.each_slice(BATCH) { |batch| batches << batch }
      batches.close
      workers = Array.new([Etc.nprocessors - 2, 1].max) do
        Thread.new do
          found = []
          while (batch = batches.pop)
            found.concat(play(front_end, batch))
          end
          found
        end
      end
      workers.flat_map(&:value).to_h
    end

    def play(front_end, batch)
      out, err, status = Open3.capture3({ "VBLANK_PLAIN_RUBY" => front_end.to_s }, RbConfig.ruby, "-I#{VBlank.root.join('lib')}",
                                        VBlank.root.join("test/support/examples_played_run.rb").to_s, *batch)
      raise "#{batch.join(', ')} on #{front_end}: #{err}" unless status.success?

      out.lines.map { |line| JSON.parse(line).values_at("example", "games") }
    end
  end

  EXAMPLES.each do |example|
    define_method(:"test_#{example}") do
      stopped = self.class.stopped(example)
      if NOT_BUILT.key?(example)
        refute_nil stopped, "#{example} builds on the compiler now. Take it off NOT_BUILT."
        assert_equal NOT_BUILT.fetch(example), without_line(stopped), "#{example} is stopped by something else now. Say so in NOT_BUILT."
      else
        assert_nil stopped, "#{example} does not build on the compiler."
        assert_equal self.class.rewritten.fetch(example), self.class.compiled.fetch(example),
                     "#{example} does not play the same on the two front ends: the pictures are by frame."
      end
    end
  end

  def test_the_list_names_examples
    assert_empty NOT_BUILT.keys - EXAMPLES, "NOT_BUILT names what is no example"
  end

  private def without_line(stopped) = stopped.sub(/(?<=\.rb):\d+/, "")
end
