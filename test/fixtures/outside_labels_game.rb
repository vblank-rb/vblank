# frozen_string_literal: true

# A game whose setup sets a constant, beside a module of its own that answers `constants` with a table of labels, as a
# port's harvested labels may, for TestOutsideState: a build looks through the game's modules for the constants setup
# set, and must list this one's as Ruby has them.
module OutsideLabelsGame
  # A port's labels, each its address.
  module Labels
    module_function

    def constants = { "VDP_CTRL" => 0xC00004 }
  end

  def self.forget
    remove_const(:SET_IN_SETUP) if const_defined?(:SET_IN_SETUP, false)
  end

  GAME = proc do
    k = defined?(SET_IN_SETUP) ? 2 : 1
    SET_IN_SETUP = k # rubocop:disable Lint/ConstantDefinitionInBlock -- the constant that has the build look
    m = n = 0
    func(:f) { n = once { k } }
    game_loop do
      call :f
      m += 1
    end
  end
end
