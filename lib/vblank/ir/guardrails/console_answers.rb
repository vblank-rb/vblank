# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error at each line of a game that asks for something the console it is built for
        # cannot do. The message names what the line asks for and the console, then why:
        #
        # > <what the line asks for>, and a <console> cannot: <why>
        #
        # The part after `cannot:` is that console's own answer for the verb, and it names the
        # part of the hardware the console lacks (each console's page lists every verb's answer).
        #
        # Where the console could do it but VBlank's build for that console does not make it yet,
        # the message reads:
        #
        # > <what the line asks for>. On a <console>, <why>
        #
        # A game built for more than one console hears, on each build, only what that console
        # cannot do. The Game Boy Advance does every verb, so a game for it alone never sees this.
        #
        # To fix it, take the line out of the build for that console (ask `built_for?` around
        # it), do the same thing another way the console can, or build the game for other
        # consoles only.
        #--
        # A game told at each line that asks for something its console cannot do, in the words that
        # console's answers have for the verb: an error, before anything is made. What a console
        # cannot do is the answers' to say (Console::Answers#refusals), and this only reports it.
        # Nothing is shown differently on any console.
        #
        # It asks the console the program was made for, through its kit, so a game for two
        # consoles hears on each build only what that console cannot do. The Advance does every
        # verb and has every part of one, so a game for it alone is never told anything here.
        #++
        class ConsoleAnswers
          NAME = :console_answers
          PLAIN_NAME = "something the console cannot do"
          TOPIC = :console

          # +leaves_unmade+ says nothing of what only the console's own build does not make yet,
          # for a program a computer's build plays.
          def initialize(leaves_unmade: false)
            @leaves_unmade = leaves_unmade
          end

          def detect(program)
            return [] unless program.kind == :program

            # A build for a computer reads as many players as any build reads, not the console's
            # controllers (Nodes::Program#described_build).
            console = program.described_build
            nodes = Reach.reachable_nodes(program)
            refusals = Console.for(console.name).answers.refusals(nodes, console, leaves_unmade: @leaves_unmade)
            without_fills_of_drawn_places(refusals).map do |refusal|
              Finding.new(check: NAME, severity: :error, node: refusal.node, message: refusal.words)
            end
          end

          private

          # A `draw_place` line is refused once: the fills of its faces would report it again, at
          # no line of the game's.
          def without_fills_of_drawn_places(refusals)
            return refusals unless refusals.any? { |refusal| refusal.node.kind == :draw_place }

            refusals.reject { |refusal| refusal.node.kind == :fill_face }
          end
        end
      end
    end
  end
end
