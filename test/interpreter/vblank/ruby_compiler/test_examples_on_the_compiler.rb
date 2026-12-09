# frozen_string_literal: true

require "test_helper"
require "etc"
require "json"
require "open3"
require "rbconfig"

# Each example names `plain_ruby: :compiled` and builds and plays on the plain Ruby compiler. An example is written
# once, as plain Ruby would write it, so the old front end is not asked to read it.
#
# Every frame's picture and the sounds it adds are played over one tape of 50 frames, as the first console an example
# names, and the build must not stop. What an example then shows is the business of its own tests; the examples were
# compared with their old builds in the emulator when they moved (the examples' own tests say what a player sees).
#
# It is here, not in test/all/: whether a game builds and what the interpreter makes of it is one answer, which no other
# run's player changes. `rake test:compiler` plays it too.
class TestExamplesOnTheCompiler < Minitest::Test
  runs_on_the_main_ractor!

  EXAMPLES = Dir[VBlank.root.join("examples/*.rb").to_s].sort
                .select { |path| File.read(path).match?(/VBlank\.game\b/) }.map { |path| File.basename(path, ".rb") }.freeze

  # How many examples one Ruby is given: starting one costs about what building an example does.
  BATCH = 3

  @playing = Mutex.new

  class << self
    # Each example's games, as played.
    def compiled = @playing.synchronize { @compiled ||= play_examples }

    # What stopped the first game of +example+ that does not build, with its line's number, or nil.
    def stopped(example) = compiled.fetch(example).filter_map { |game| game["stopped"] }.first

    private

    def play_examples
      batches = Queue.new
      EXAMPLES.each_slice(BATCH) { |batch| batches << batch }
      batches.close
      found = Array.new([Etc.nprocessors - 2, 1].max) { Thread.new { play_batches(batches) } }.flat_map(&:value)
      found.to_h
    end

    def play_batches(batches)
      found = []
      while (batch = batches.pop)
        found.concat(play(batch))
      end
      found
    end

    def play(batch)
      out, err, status = Open3.capture3(RbConfig.ruby, "-I#{VBlank.root.join('lib')}",
                                        VBlank.root.join("test/support/examples_played_run.rb").to_s, *batch)
      raise "#{batch.join(', ')}: #{err}" unless status.success?

      out.lines.map { |line| JSON.parse(line).values_at("example", "games") }
    end
  end

  EXAMPLES.each do |example|
    define_method(:"test_#{example}") do
      assert_includes VBlank.root.join("examples/#{example}.rb").read, "plain_ruby: :compiled",
                      "#{example} must name plain_ruby: :compiled"
      assert_nil self.class.stopped(example), "#{example} does not build on the compiler."
    end
  end
end
