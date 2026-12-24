# frozen_string_literal: true

# The three screens of the dive are each a scene class: what a scene declares goes in its
# `initialize`, and what it does each frame goes in `update`. They tell the game's loop which one is
# next through a Flow, which they and the loop share.
module Dive
  # Which screen the game is on, and whether the next dive starts from the top.
  class Flow
    attr_accessor :state, :fresh

    def initialize
      @state = TITLE
      @fresh = true
    end
  end
end
