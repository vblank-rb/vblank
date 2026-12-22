# frozen_string_literal: true

require "test_helper"

# The native, JavaScript and Ruby lowerings' checked runs for a game of a console the test names,
# on whatever console the run plays games as. A run's own player (`game_player`) refuses a game
# built for another console, which a test under test/lowering/ meets on every console but one.
# Everything else the player refuses is refused here too: what the game's build would refuse
# (Testing::BuildChecks), so a game its console cannot make never plays and passes.
module NamedConsoleRuns
  # A checked run that first refuses what the build of the game's console refuses.
  module RefusesUnbuildable
    def run(program, max_steps: nil, frames: nil)
      VBlank::Testing::BuildChecks.refuse_unbuildable!(program)
      super
    end
  end

  class Native < VBlank::IR::Backends::Native::CheckedRun
    include RefusesUnbuildable
  end

  class JS < VBlank::IR::Backends::JS::CheckedRun
    include RefusesUnbuildable
  end

  class Ruby < VBlank::IR::Backends::Ruby::CheckedRun
    include RefusesUnbuildable
  end
end
