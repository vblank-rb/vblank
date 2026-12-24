# frozen_string_literal: true

module Dive
  # The surface seen from below. Its backgrounds are its own, and that is what lets the title turn
  # one layer while the dive turns none: the console is told which arrangement it is in as each
  # scene takes over.
  class TitleScene < VBlank::Scene
    def initialize(flow)
      @flow = flow
      @title = Title.new(self)
    end

    def update
      @title.update
      @flow.state = PLAY if pressed(:start)
    end
  end
end
