# frozen_string_literal: true

# The part test_saves_keep_everything_reopened_class.rb reopens, a game file of its own.

# Marked late, by test_saves_keep_everything_reopened_class.rb reopening the class once an object
# of it has started: @bonus gets its first number only when game code calls #start_bonus.
class LateScreenFlash
  game_variables :damage, :bonus

  def initialize
    @damage = 0
  end

  def damage = @damage

  def hurt = @damage += 1

  def start_bonus
    @bonus = 5
  end
end
