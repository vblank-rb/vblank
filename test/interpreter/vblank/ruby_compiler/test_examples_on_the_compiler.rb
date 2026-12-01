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
# Every frame's picture and the sounds it adds are compared, over one tape of 50 frames, as the first
# console an example names. What an example does on another console, later, or for another button is not
# seen here, and nor is a difference that neither the screen nor the speaker shows.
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
    chip_band: "chip_band.rb: `fade_music_in` cannot run on the console yet.",
    clock: "redraw_on_change.rb: `changed`, a method of VBlank's own, cannot run on the console yet.",
    corridor: "corridor.rb: A block given to `inside` cannot run on the console yet.",
    dive: "title.rb: A block given to `image` cannot run on the console yet.",
    everywhere: "everywhere.rb: A block given to `bounce!` cannot run on the console yet.",
    floating_digits: "floating_digits.rb: `[]` on Hash cannot run on the console yet.",
    grid_cursor: "grid_cursor.rb: `proc` cannot run on the console yet.",
    hero: "save_data :file was asked to keep 120. A record keeps the game's own state: a number the game changes, an Array the game changes, or an Array of Structs. To fix this, give it one of those.",
    jukebox: "jukebox.rb: `menu` cannot run on the console yet.",
    lake: "lake.rb: `x=` on VBlank::DSL::HardwareSprite cannot run on the console yet.",
    meadow: "meadow.rb: `pixelate_out` cannot run on the console yet.",
    piano: "piano.rb: `[]` on Hash cannot run on the console yet.",
    pong: "pong.rb: `fade_music_in` cannot run on the console yet.",
    pong_gbc: "pong_gbc.rb: `fade_music_in` cannot run on the console yet.",
    shmup: "shmup.rb: A block given to `layer` cannot run on the console yet.",
    sparks: "sparks.rb: A Sparks::Spark made as the game plays, handed to `<<`, cannot run on the console yet.",
    tower: "tower.rb: `[]` on Hash cannot run on the console yet.",
    two_rooms: "two_rooms.rb: A block given to `map` cannot run on the console yet.",
    wanderers: "wanderers.rb: `each` on Array cannot run on the console yet."
  }.transform_keys(&:to_s).freeze

  EXAMPLES = Dir[VBlank.root.join("examples/*.rb").to_s].sort
                .select { |path| File.read(path).match?(/VBlank\.game\b/) }.map { |path| File.basename(path, ".rb") }.freeze

  # How many examples one Ruby is given: starting one costs about what building an example does.
  BATCH = 3

  @playing = Mutex.new

  class << self
    # Each example's games on the compiler, and those of the ones not on the list on today's front end.
    def compiled = played.fetch(:compiled)
    def rewritten = played.fetch(:rewritten)

    # What stopped the first game of +example+ that does not build, with its line's number, or nil.
    def stopped(example) = compiled.fetch(example).filter_map { |game| game["stopped"] }.first

    private

    # Once, whichever test asks first: without Ractors the tests run in threads.
    def played = @playing.synchronize { @played ||= play_examples }

    def play_examples
      batches = Queue.new
      { compiled: EXAMPLES, rewritten: EXAMPLES - NOT_BUILT.keys }.each do |front_end, examples|
        examples.each_slice(BATCH) { |batch| batches << [front_end, batch] }
      end
      batches.close
      found = Array.new([Etc.nprocessors - 2, 1].max) { Thread.new { play_batches(batches) } }.flat_map(&:value)
      found.group_by(&:first).transform_values { |each_found| each_found.to_h { |_, example, games| [example, games] } }
    end

    def play_batches(batches)
      found = []
      while (front_end, batch = batches.pop)
        found.concat(play(front_end, batch).map { |example, games| [front_end, example, games] })
      end
      found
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
                     "#{example} does not play the same on the two front ends (by frame)."
      end
    end
  end

  def test_the_list_names_examples
    assert_empty NOT_BUILT.keys - EXAMPLES, "NOT_BUILT names what is no example"
  end

  private def without_line(stopped) = stopped.sub(/(?<=\.rb):\d+/, "")
end
