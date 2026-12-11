# frozen_string_literal: true

# The part test_saves_keep_everything_reopened_class.rb reopens, a game file of its own: the
# test reads it as the old rewrite does, and test_saves_keep_everything.rb reads screen_flash.rb
# on the compiler.

# Marked late, by test_saves_keep_everything_reopened_class.rb reopening the class once an object
# of it has started: @damage has its first number then, and @bonus gets its own only when game
# code calls #start_bonus.
class LateScreenFlash
  game_variables :damage, :bonus

  def initialize
    @damage = 0
  end

  def start_bonus
    @bonus = 5
  end
end
