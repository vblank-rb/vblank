# frozen_string_literal: true

# Examples built and played in a Ruby of its own, on the front end VBLANK_PLAIN_RUBY names, for the
# test that compares the two (test/interpreter/vblank/ruby_compiler/test_examples_on_the_compiler.rb).
# A Ruby of its own because a game's files are read one way or the other as they are loaded
# (VBlank.require_game_file), and one process loads them once.
#
#   VBLANK_PLAIN_RUBY=compiled ruby -Ilib test/support/examples_played_run.rb pong breakout
#
# Prints a line of JSON for each example: its games, each with what stopped its build, or a digest of
# each frame's picture and of the sounds the frame added.

require "vblank"
require "digest"
require "json"
require "stringio"
require "timeout"

module ExamplesPlayedRun
  # The buttons held, and for how many frames, in turn. The frames differ, so a game that moves by
  # them is not back where it started.
  TAPE = [[[], 2], [%i[start], 2], [[], 3], [%i[a], 2], [%i[right], 9], [%i[down], 5], [%i[right a], 4],
          [[], 2], [%i[up], 3], [%i[left], 4], [%i[b], 2], [%i[down], 7], [%i[start], 2], [[], 3]].freeze
  HELD = TAPE.flat_map { |buttons, frames| [buttons] * frames }.freeze
  FRAMES = HELD.size

  # How long one game may take to build and play, in seconds.
  LIMIT = 60

  module_function

  def games_of(example)
    VBlank.forget_registered_games!
    require VBlank.root.join("examples", "#{example}.rb").to_s
    VBlank.registered_games
  end

  # +game+ built as its first console with every check a build makes, and played.
  def played(game)
    Timeout.timeout(LIMIT) do
      program = game.checked_program(err: StringIO.new, for_computer: false)
      frames = {}
      heard = 0
      player = VBlank::IR::Backends::Reference.new
      player.input_each_frame { |frame| HELD[frame - 1] || [] }
      player.each_vblank do |frame|
        frames[frame] = digest(player.screen.shown.pack("l*") + player.audio.drop(heard).inspect)
        heard = player.audio.size
      end
      player.run(program, frames: FRAMES)
      # A game with no loop ends before its first vblank.
      frames[:last] = digest(player.screen.shown.pack("l*") + player.audio.drop(heard).inspect)
      { frames: frames }
    end
  rescue StandardError => e
    # Several refused lines are listed after a line that counts them: the first listed is what stopped it.
    words = e.is_a?(VBlank::RubyCompiler::Refused::Several) ? e.message.split("\n\n")[1] : e.message
    { stopped: words.lines.first.to_s.strip, error: e.class.name }
  end

  def digest(bytes) = Digest::MD5.hexdigest(bytes)
end

ARGV.each do |example|
  games = ExamplesPlayedRun.games_of(example).map { |game| ExamplesPlayedRun.played(game) }
  puts JSON.generate(example: example, games: games)
end
