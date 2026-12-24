# frozen_string_literal: true

# Helpers of a game written in a file outside the folder of the game that uses them, for TestOutsideState: what setup
# changes in them is put back between builds as what it changes in the game's own folder is.
module OutsideHelpers
  # Its constants stay as made, not frozen as a test file's are: setup changes them, as a game's can.
  def self.const_added(_name) = nil

  LIST = []

  # An object of a class with no name, whose method changes a list.
  ANON = Class.new { def go = (OutsideHelpers::LIST << 1).size }.new

  # A class whose class variable setup changes, through it or a subclass.
  class Base
    @@count = 0 # rubocop:disable Style/ClassVars -- the class variable setup changes

    def self.bump = @@count += 1 # rubocop:disable Style/ClassVars -- as above
    def self.count = @@count # rubocop:disable Style/ClassVars -- as above
  end

  class Sub < Base; end

  # A module whose class variable a class that includes it changes.
  module Counting
    @@hits = 0 # rubocop:disable Style/ClassVars -- the class variable setup changes

    def hit = @@hits += 1 # rubocop:disable Style/ClassVars -- as above
  end

  class User
    include Counting
  end

  # A helper's own tally of the calls made of it, in a file that is not the game's.
  class Tally
    @@calls = 0 # rubocop:disable Style/ClassVars -- the class variable setup changes

    def self.count_call = @@calls += 1 # rubocop:disable Style/ClassVars -- as above
    def self.calls = @@calls # rubocop:disable Style/ClassVars -- as above
  end

  def self.reset
    LIST.clear
    Base.class_variable_set(:@@count, 0)
    Counting.class_variable_set(:@@hits, 0)
    Tally.class_variable_set(:@@calls, 0)
  end
end
