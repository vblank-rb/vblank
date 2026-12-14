# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A module written in a file of another folder than the game's, as a library's is: Ruby is told its code is there.
Object.class_eval(<<~RUBY, "/elsewhere/masks.rb", 1) # rubocop:disable Style/DocumentDynamicEvalDefinition -- a module given a file outside the game's folder
  ELSEWHERE_STEP = 4

  module ElsewhereMasks
    BYTE = 0xFF
    LEFT = :left
    ROWS = [1, 2].freeze

    module Inner
      STEP = 3
    end
  end
RUBY

# A game that opts in with `plain_ruby: :compiled` is built by the compiler from plain Ruby to the
# IR: its setup runs as Ruby, and its per-frame code is compiled from its tree. It plays as the same
# game plays on the default front end, and what a console cannot run stops the build with the one
# compiler error, naming the line.
# A part whose own methods are named as Kernel's that run programs: its own come first, as Ruby calls them.
class GameBlockSpawner
  attr_reader :made

  def initialize = @made = 0
  def spawn(count) = @made += count
  def system(count) = @made -= count
  def step = spawn(3) + system(1)
end

# Constants of the game's own folder that a class gets by including a module, as a game's test includes the game's module.
module IncludedGameRows
  INCLUDED_ROWS = [4, 9].freeze
end

class TestGameBlock < Minitest::Test
  include RubyAnswers
  include IncludedGameRows

  Refused = VBlank::RubyCompiler::Refused

  CONSOLES = %i[gba gbc snes genesis ps1 dos].freeze

  # A screen, a number that counts every pass, and one that counts only while A is held.
  def self.counting_game(plain_ruby)
    VBlank.game("COUNTING", consoles: CONSOLES, plain_ruby: plain_ruby) do
      screen :bitmap
      passes = 0
      presses = 0
      game_loop do
        passes += 1
        if held(:a)
          presses += 2
          fill_rect 10, 10, 8, 8, :white
        else
          presses -= 1
          fill_rect 10, 10, 8, 8, :blue
        end
        fill_rect 30, 10, 4, 4, :red if presses > 4
        fill_rect 30, 10, 4, 4, :black unless presses > 4
      end
    end
  end

  # Held on the passes from the third to the sixth.
  A_HELD = ->(frame) { (2..5).cover?(frame) ? [:a] : [] }

  private def played(game, frames)
    game_player.input_each_frame(&A_HELD).run(game.program(console: game_console), frames: frames)
  end

  # A is held on passes 3 to 6: presses falls by 1 on each of the two passes before (to -2), climbs
  # by 2 on each of the four held (to 6), and falls by 1 on each of the last two (to 4), so the red
  # square, which shows while presses is over 4, is not up after pass 8.
  def test_the_counting_game_counts_its_passes_and_presses
    player = played(TestGameBlock.counting_game(:compiled), 8)

    assert_equal [8, 4], [player[:passes], player[:presses]]
    assert_equal shown(:black), player.screen.pixel(31, 11)
  end

  def test_the_counting_game_draws_while_a_is_held
    held = played(TestGameBlock.counting_game(:compiled), 4)
    let_go = played(TestGameBlock.counting_game(:compiled), 8)

    assert_equal shown(:white), held.screen.pixel(12, 12)
    assert_equal shown(:blue), let_go.screen.pixel(12, 12)
  end

  # The red square shows from the pass on which presses first climbs past 4, and not before.
  def test_a_test_on_a_number_the_game_works_out_draws_when_it_holds
    shows = (1..8).map do |frames|
      player = played(TestGameBlock.counting_game(:compiled), frames)
      [player[:presses] > 4, player.screen.pixel(31, 11) == shown(:red)]
    end

    assert_includes shows, [false, false]
    assert_includes shows, [true, true]
    assert(shows.all? { |over, red| over == red }, "red shows exactly while presses is over 4: #{shows.inspect}")
  end

  def test_an_unknown_setting_for_plain_ruby_is_refused
    error = assert_raises(ArgumentError) { VBlank.game("ODD", consoles: %i[gba], plain_ruby: :new) { screen :bitmap } }

    assert_match(/plain_ruby:/, error.message)
    assert_match(/:compiled/, error.message)
  end

  # --- what a console cannot run ---

  def test_eval_in_per_frame_code_is_refused_naming_its_line
    line = __LINE__ + 4
    game = VBlank.game("EVAL", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      game_loop do
        eval("1 + 1")
      end
    end

    error = assert_raises(Refused) { game.program }
    assert_match(/test_game_block\.rb:#{line}: `eval` cannot run on the console/, error.message)
    assert_match(/To fix this/, error.message)
  end

  def test_system_in_per_frame_code_is_refused
    game = VBlank.game("SYSTEM", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      game_loop { system("ls") }
    end

    error = assert_raises(Refused) { game.program }
    assert_match(/`system` cannot run on the console/, error.message)
  end

  # A method of the game's own named `spawn` or `system` is the game's, called by its name with no receiver.
  def test_a_part_s_own_method_named_as_kernel_s_spawn
    agrees("spawn of a part", reads: %i[m], passes: 3, on: COMPILER) do
      spawner = GameBlockSpawner.new
      m = 0
      game_loop { m = spawner.step }
    end
  end

  def test_io_in_per_frame_code_is_refused
    game = VBlank.game("FILES", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      game_loop { IO.read("level.txt") }
    end

    error = assert_raises(Refused) { game.program }
    assert_match(/`IO` cannot run on the console/, error.message)
    assert_match(/no files/, error.message)
  end

  def test_a_method_made_while_the_game_plays_is_refused
    game = VBlank.game("DEF", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      game_loop do
        def step = 1
      end
    end

    error = assert_raises(Refused) { game.program }
    assert_match(/`def` cannot run on the console/, error.message)
  end

  def test_ruby_the_compiler_does_not_build_yet_says_so
    game = VBlank.game("LATER", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      left = 3
      other = 4
      game_loop { left, other = [other, left].reverse }
    end

    error = assert_raises(Refused) { game.program }
    assert_match(/cannot run on the console yet/, error.message)
    assert_match(/write that part of the game another way/, error.message)
  end

  # Each reaches a method or a place by a name given as a value. None runs while building.
  def test_calls_made_by_a_given_name_are_refused
    calls = {
      "send" => -> { VBlank.game("SEND", consoles: %i[gba], plain_ruby: :compiled) { game_loop { send(:system, "true") } } },
      "__send__" => -> { VBlank.game("SEND2", consoles: %i[gba], plain_ruby: :compiled) { game_loop { __send__(:eval, "1") } } },
      "public_send" => -> { VBlank.game("SEND3", consoles: %i[gba], plain_ruby: :compiled) { game_loop { public_send(:frozen?) } } },
      "instance_variable_set" => lambda {
        VBlank.game("POKE", consoles: %i[gba], plain_ruby: :compiled) { game_loop { instance_variable_set(:@poked, 1) } }
      },
      "instance_variable_get" => lambda {
        VBlank.game("PEEK", consoles: %i[gba], plain_ruby: :compiled) do
          score = var :score, 0
          game_loop { score.instance_variable_get(:@name) }
        end
      }
    }
    calls.each do |name, game|
      error = assert_raises(Refused, name) { game.call.program }
      assert_match(/`#{name}` cannot run on the console\./, error.message)
      assert_match(/by the name written in the game/, error.message)
    end
  end

  def test_a_method_every_object_has_is_no_verb
    game = VBlank.game("TAP", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      game_loop { freeze }
    end

    error = assert_raises(Refused) { game.program }
    assert_match(/`freeze` cannot run on the console yet/, error.message)
  end

  def test_a_constant_named_from_the_top_goes_through_the_rule
    game = VBlank.game("TOP", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      game_loop { Object::File.read("level.txt") }
    end

    error = assert_raises(Refused) { game.program }
    assert_match(/`(Object|File)`/, error.message)
  end

  def test_a_constant_inside_an_allowed_module_with_words_of_its_own_keeps_them
    game = VBlank.game("INSIDE", consoles: %i[gba], plain_ruby: :compiled, allow: %w[Object]) do
      screen :bitmap
      game_loop { Object::IO.read("level.txt") }
    end

    error = assert_raises(Refused) { game.program }
    assert_match(/`IO` cannot run on the console/, error.message)
  end

  # A number is held by the console wherever its constant is written, so it needs no `allow:`.
  def test_a_number_constant_of_a_module_outside_the_game_s_folder
    agrees("ElsewhereMasks::BYTE and ElsewhereMasks::Inner::STEP", reads: %i[m], passes: 3, on: COMPILER) do
      m = 1
      game_loop { m = ((m * 300) & ElsewhereMasks::BYTE) + ElsewhereMasks::Inner::STEP + (ElsewhereMasks::LEFT == :left ? 1 : 0) + ELSEWHERE_STEP }
    end
  end

  # Ruby finds the constant in a module the class includes, where the line is written inside the class.
  def test_a_constant_of_a_module_the_class_includes_is_the_game_s_when_it_is_in_the_game_s_folder
    agrees("INCLUDED_ROWS[1]", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop { m += INCLUDED_ROWS[1] }
    end
  end

  def test_a_constant_outside_the_game_s_folder_that_is_no_number_is_refused
    refused("ElsewhereMasks::ROWS", /`ElsewhereMasks` is not part of your game/, on: :compiled) do
      m = 0
      game_loop { m += ElsewhereMasks::ROWS.first }
    end
    # Defined nowhere: Ruby's NameError on the first pass, which a build that always stops there names.
    refused("ElsewhereNone::BYTE", /test_game_block\.rb:\d+: uninitialized constant TestGameBlock::ElsewhereNone \(NameError\)/, on: :compiled) do
      m = 0
      game_loop { m += ElsewhereNone::BYTE }
    end
    refused("ElsewhereMasks::Missing::BYTE", /`ElsewhereMasks` is not part of your game/, on: :compiled) do
      m = 0
      game_loop { m += ElsewhereMasks::Missing::BYTE }
    end
  end

  def test_an_unknown_constant_in_per_frame_code_is_refused_naming_its_line
    line = __LINE__ + 3
    game = VBlank.game("LIBRARY", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      game_loop { Prism.parse("1") }
    end

    error = assert_raises(Refused) { game.program }
    assert_match(/`Prism` is not part of your game/, error.message)
    assert_match(/allow:/, error.message)
    assert_match(/test_game_block\.rb:#{line}/, error.message)
  end

  def test_a_constant_named_in_setup_is_ruby
    game = VBlank.game("SETUP", consoles: CONSOLES, plain_ruby: :compiled) do
      screen :bitmap
      size = Prism.parse("1 + 1").value.statements.body.size * 4
      game_loop { fill_rect 0, 0, size, size, :white }
    end

    assert_equal shown(:white), game_player.run(game.program(console: game_console), frames: 1).screen.pixel(3, 3)
  end

  def test_allow_lets_a_constant_through
    game = VBlank.game("ALLOWED", consoles: CONSOLES, plain_ruby: :compiled, allow: %w[Prism]) do
      screen :bitmap
      game_loop { fill_rect 0, 0, 4, 4, :white if Prism::VERSION }
    end

    assert_equal shown(:white), game_player.run(game.program(console: game_console), frames: 1).screen.pixel(1, 1)
  end
end
