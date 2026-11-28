# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A switch the game flips, kept where a global or a class variable holds it.
CompiledGlobalSwitch = Struct.new(:on)

# A part whose once reads a switch its class keeps in a class variable.
class CompiledClassSwitch
  @@switch = nil # rubocop:disable Style/ClassVars -- the class variable a once reads

  def self.keep(switch) = @@switch = switch # rubocop:disable Style/ClassVars -- the class variable a once reads
  def first(game) = game.once { @@switch.on ? 1 : 2 }
end

# A once that reaches a part the game changes through a global or a class variable is made as the
# game plays, as one that reaches it through a local is: Ruby says 1 for each, on the first pass.
# Reading either as the game plays is not built yet, so each is refused rather than answered.
class TestOnceGlobals < Minitest::Test
  include RubyAnswers

  # A global and a class variable are the whole process's, which a test in a Ractor cannot reach.
  runs_on_the_main_ractor!

  def test_a_once_that_reads_a_global_holding_a_part_the_game_changes_is_made_as_the_game_plays
    refused("$compiled_switch = sw; once { $compiled_switch.on }", /`\$compiled_switch`/, on: :compiled) do
      sw = CompiledGlobalSwitch.new(false)
      $compiled_switch = sw # rubocop:disable Style/GlobalVars -- the global a once reads
      m = 0
      game_loop do
        sw.on = !sw.on
        m = once { $compiled_switch.on ? 1 : 2 } # rubocop:disable Style/GlobalVars -- the global a once reads
      end
    end
  end

  def test_a_once_that_reads_a_class_variable_holding_a_part_the_game_changes_is_made_as_the_game_plays
    refused("once { @@switch.on } in a part's method", /`@@switch`/, on: :compiled) do
      sw = CompiledGlobalSwitch.new(false)
      CompiledClassSwitch.keep(sw)
      part = CompiledClassSwitch.new
      m = 0
      game_loop do
        sw.on = !sw.on
        m = part.first(self)
      end
    end
  end
end
