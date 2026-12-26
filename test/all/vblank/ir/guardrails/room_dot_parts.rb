# frozen_string_literal: true

# A class of the game, for TestIRGuardrailStopFromPowerOn.
RoomDot = Struct.new(:x)

# A method that divides by one of two written numbers, with a call of another method between.
module ChosenDivisor
  def self.other(number) = number > 5 ? number * 2 : number + 1

  def self.share(number)
    frames = number.odd? ? 22 : 14
    (other(number) * number / frames) + (number % frames)
  end
end
