# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a `once` that runs while the game plays, on a game built on the plain
        # Ruby compiler:
        #
        # > The `once` at <file:line> runs while the game plays, on the first pass that gets to it.
        # > It <reads `level`, which the game changes as it plays>. This costs one flag and
        # > one test on each pass. To run it while the game builds, make the part in a scene class's
        # > `initialize`, or above `game_loop`.
        #
        # A `once` that only makes new things from values setup made runs while the game is built,
        # and costs the game nothing. One that reads or changes a
        # value the game works out, draws, or does anything else, is one Ruby runs on the pass it
        # is first reached, and the game does the same.
        #
        #--
        # What costs nothing is RubyCompiler::OnceAllowList.
        # Reports from data rather than from the tree: the build learned which onces it made as
        # the game plays (RubyCompiler::Once::MadeAsPlayed), and the flag it made for each is a
        # variable like any other. PerFrameVerbs#played_once_notes is the list.
        #++
        class OnceMadeAsPlayed
          NAME = :once_made_as_played
          PLAIN_NAME = "a `once` that runs while the game plays"
          TOPIC = :speed

          # @param notes [Array<RubyCompiler::Once::Note>] one for each such once
          def initialize(notes)
            @notes = notes
          end

          def detect(_program)
            @notes.map { |note| Finding.new(check: NAME, severity: :warning, message: message(note), node: :program) }
          end

          private

          def message(note)
            "The `once` at #{note.place} runs while the game plays, on the first pass that gets to it. It " \
              "#{note.reason}. This costs one flag and one test on each pass. To run it while the game builds, " \
              "make the part in a scene class's `initialize`, or above `game_loop`."
          end
        end
      end
    end
  end
end
