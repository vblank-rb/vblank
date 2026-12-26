#!/usr/bin/env ruby
# frozen_string_literal: true

# Programs made at random for the plain Ruby compiler, each run as plain Ruby and as the game on the
# interpreter and compared as each pass ends. For while a piece of the compiler is built:
#
#   rake test:compiler:random                              a minute of programs
#   SECONDS=20 SEED=123 KIND=choices rake test:compiler:random
#
# It prints one seed, stops at the first program that answers otherwise than Ruby (or is refused, or raises),
# and prints that program with the lines taken out that it fails without. What it finds becomes a written case
# in test/all/vblank/ruby_compiler/. Nothing here is part of the suite.

require "bundler/setup"
require "minitest"
require "timeout"
require "tmpdir"

$LOAD_PATH.unshift(File.expand_path("../test", __dir__), File.expand_path("../lib", __dir__))
# The library's test kit asks minitest to run the tests as the program ends, and there are none here.
Minitest.singleton_class.define_method(:autorun) { nil }
require "vblank/testing"
require "ruby_answers"
%w[objects arrays made_arrays choices object_arrays self_calls].each { |name| require_relative "compiler_random/#{name}" }

module CompilerRandom
  KINDS = { "objects" => Objects, "arrays" => Arrays, "made_arrays" => MadeArrays, "choices" => Choices, "object_arrays" => ObjectArrays,
            "self_calls" => SelfCalls }.freeze

  # How long a failing program is made smaller for.
  SHRINK_SECONDS = 20

  # How long one program may take: with a line taken out, a loop can have no end.
  PROGRAM_SECONDS = 10

  # A program drawn, with what it is compared by.
  Drawn = Data.define(:kind, :source, :reads, :passes, :rooms)

  # Plays programs. It is a test only for the assertions RubyAnswers makes.
  class Player < Minitest::Test
    include VBlank::Testing # game_player
    include RubyAnswers

    def initialize = super("play")

    # Why +drawn+ with its source replaced by +source+ does not answer as Ruby does, or nil where it does.
    def failure(drawn, source = drawn.source)
      Dir.mktmpdir("compiler_random") do |folder|
        path = File.join(folder, "program.rb")
        File.write(path, source)
        # A program, written to a file of its own so the compiler reads its tree as a game's.
        game = eval(source, empty_binding, path, 1) # rubocop:disable Security/Eval -- the program this tool made
        Timeout.timeout(PROGRAM_SECONDS) { agrees("program", reads: drawn.reads, passes: drawn.passes, on: COMPILER, rooms: drawn.rooms, &game) }
      end
      nil
    # A line taken out can leave a method that calls itself with no end.
    rescue Minitest::Assertion, StandardError, SyntaxError, SystemStackError => e
      e
    end

    private

    def empty_binding = binding
    def answer_parts = [*super, *Object.constants.grep(/\AGenerated/).map(&:to_s)]
  end

  module_function

  def run(seed:, seconds:, kinds:)
    puts "SEED=#{seed}"
    random = Random.new(seed)
    player = Player.new
    stop_at = now + seconds
    drawn = 0
    while now < stop_at
      program = draw(kinds[drawn % kinds.size], random)
      drawn += 1
      failed = player.failure(program) or next
      puts "Program #{drawn} (#{program.kind}) fails: #{words(failed)}", "Made smaller for up to #{SHRINK_SECONDS} s:"
      puts shrunk(player, program, failed)
      return false
    end
    puts "#{drawn} programs answer as Ruby does"
    true
  end

  def draw(kind, random)
    program = kind.new(random)
    source = program.source
    Drawn.new(kind: kind.name[/\w+\z/], source: source, reads: program.reads, passes: program.passes, rooms: program.rooms)
  end

  # The program with every run of lines taken out that it fails the same way without.
  def shrunk(player, program, failed)
    stop_at = now + SHRINK_SECONDS
    lines = program.source.lines
    size = lines.size / 2
    while size.positive? && now < stop_at
      at = 0
      while at < lines.size && now < stop_at
        fewer = lines[0...at] + lines.drop(at + size)
        same?(player.failure(program, fewer.join), failed) ? lines = fewer : at += size
      end
      size /= 2
    end
    lines.join
  end

  def same?(one, other) = one.class == other.class && one.message[/\A[^:]*/] == other.message[/\A[^:]*/] && !one.is_a?(SyntaxError)

  def words(error) = "#{error.class}: #{error.message.lines.first(4).join.strip}"

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

if $PROGRAM_NAME == __FILE__
  kinds = ENV["KIND"] ? [CompilerRandom::KINDS.fetch(ENV["KIND"])] : CompilerRandom::KINDS.values
  seed = Integer(ENV.fetch("SEED", Random.new_seed % 1_000_000))
  exit CompilerRandom.run(seed: seed, seconds: Integer(ENV.fetch("SECONDS", 60)), kinds: kinds)
end
