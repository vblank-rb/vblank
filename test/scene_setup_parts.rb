# frozen_string_literal: true

# The twin of the part in test/all/vblank/ruby_compiler/test_scene_setup.rb, brought in by `VBlank.require_game_file`, so that today's front
# end reads its methods as game code. The compiler reads a file that did not come in so.

# A part of a game's that is counted in +made+, and keeps what it is given.
class AnswerSceneSetupRead
  def initialize(made, list = [], other = nil)
    made << made.size
    @list = list
    @other = other
    @steps = 0
    other&.note
    @number = made.size
  end

  attr_reader :list, :number, :steps

  def note = @steps += 10

  def step
    @steps += 1
    @other&.note if @steps == 3
    @steps + @number
  end

  def restart = @steps = 0
end
