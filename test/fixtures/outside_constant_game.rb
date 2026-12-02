# frozen_string_literal: true

# A game whose setup sets a constant, as a game's file can, for TestOutsideState: Ruby sets it once, and a build again
# finds it set unless what setup set is put back.
module OutsideConstantGame
  def self.forget
    remove_const(:SET_IN_SETUP) if const_defined?(:SET_IN_SETUP, false)
  end

  GAME = proc do
    k = defined?(SET_IN_SETUP) ? 2 : 1
    SET_IN_SETUP = k # rubocop:disable Lint/ConstantDefinitionInBlock -- the constant the case is about
    m = n = 0
    func(:f) { n = once { k } }
    game_loop do
      call :f
      m += 1
    end
  end
end
