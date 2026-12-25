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
        # A game built for more than one console hears, on each build, only what that console
        # cannot do. The Game Boy Advance does every verb, so a game for it alone never sees this.
        #
        # To fix it, take the line out of the build for that console (ask `built_for?` around
        # it), do the same thing another way the console can, or build the game for other
        # consoles only.
        #
        # One warning here is about sprites, not a verb. A console that draws only so many sprites
        # on one row of the screen leaves the rest of that row out:
        #
        # > <count> pieces of sprites stand on row <row> of the screen at once. A <console> draws
        # > <most> on any one row and leaves the rest out of it. To fix this, move some of them to
        # > another row, or use fewer letters there.
        #
        # It is given for sprites that never move, such as a line of tiled text, since those are
        # the ones the build can count. Sprites that one pass never shows together, such as two
        # messages in the arms of one `if`, count as the larger of them.
        #
        #--
        # A game told at each line that asks for something its console cannot do, in the words that
        # console's answers have for the verb: an error, before anything is made. What a console
        # cannot do is the answers' to say (Console::Answers#refusals), and this only reports it.
        # Nothing is shown differently on any console, so nothing is only warned of but a crowded
        # row (below).
        #
        # It asks the console the program was made for, through its kit, so a game for two
        # consoles hears on each build only what that console cannot do. The Advance does every
        # verb and has every part of one, so a game for it alone is never told anything here.
        #
        # One thing is not a verb's: a console that draws only so many sprites on one row of the
        # screen leaves the rest out of that row. Where sprites that never move — a line of tiled
        # text, say — put more than that on a row, that row is named.
        #++
        class ConsoleAnswers
          NAME = :console_answers
          PLAIN_NAME = "something the console cannot do"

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
            nodes = program.walk.to_a
            refusals = Console.for(console.name).answers.refusals(nodes, console)
            refusals = refusals.reject { |refusal| refusal.because == :not_made } if @leaves_unmade
            refused = refusals.map do |refusal|
              Finding.new(check: NAME, severity: :error, node: refusal.node, message: refusal.words)
            end
            refused + crowded_rows(program, nodes, console)
          end

          private

          # Rows of the screen where sprites that never move — their place and picture written in
          # the program — come to more than +console+ draws on one row in one scene, each row named
          # once. Only what one pass can show is counted (ShownTogether). A console whose rows the
          # build does not count (Console::Description#sprites_a_row) is told nothing.
          def crowded_rows(program, nodes, console)
            most = console.sprites_a_row or return []
            pictures = nodes.select { |node| node.kind == :bitmap }.to_h { |node| [node.name, node] }
            shown = ShownTogether.new(program)
            nodes.select { |node| node.kind == :object && fixed?(node) }.group_by(&:scene).flat_map do |_, objects|
              on_row = Hash.new { |rows, row| rows[row] = {} } # row => { sprite's name => its pieces on it }
              objects.each do |obj|
                picture = pictures[obj.poses.first]
                next unless picture

                top = obj.y.value
                columns = (picture.width + 7) / 8
                (top...(top + picture.height)).each { |row| on_row[row][obj.name] = columns }
              end
              row, count = first_crowded_row(on_row, shown, most, console.screen_height)
              next [] unless row

              blamed = objects.find { |obj| obj.y.value <= row } || :program
              [Finding.new(check: NAME, severity: :warning, node: blamed.respond_to?(:source) ? blamed : program,
                           message: "#{count} pieces of sprites stand on row #{row} of the screen at once. A " \
                                    "#{console.title} draws #{most} on any one row and leaves the rest out of it. " \
                                    "To fix this, move some of them to another row, or use fewer letters there.")]
            end
          end

          # The highest row on the screen with more than +most+ pieces shown at once, and how many,
          # or nil. A row whose sprites fit all together is not asked which of them show together.
          def first_crowded_row(on_row, shown, most, height)
            on_row.keys.select { |row| row.between?(0, height - 1) }.sort.each do |row|
              pieces = on_row.fetch(row)
              next if pieces.values.sum <= most

              count = shown.largest(pieces.keys) { |name| pieces.fetch(name) }.sum { |name| pieces.fetch(name) }
              return [row, count] if count > most
            end
            nil
          end

          def fixed?(obj) = [obj.x, obj.y, obj.pose].all? { |part| part.kind == :int }
        end
      end
    end
  end
end
