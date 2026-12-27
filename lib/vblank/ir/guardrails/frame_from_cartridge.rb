# frozen_string_literal: true

require VBlank.root.join("lib/vblank/messages/plain_words").to_s

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning that the code of the `game_loop` did not fit in the console's quick memory,
        # so it runs from the cartridge, which is slower. Where the build did not measure the
        # game:
        #
        # > The game loop's body did not fit in the console's quick memory. It needs <size>,
        # > and <size> was free when its turn came. So the whole frame runs from the
        # > cartridge, at about two and a half times slower than it could. The cause is not
        # > the work the loop does. The cause is how much code is in it. This matters only if the
        # > game misses frames. To see if it does, and what was kept in the quick memory, run
        # > `vblank profile` on the game file. If it misses none, leave the code as it is. If it
        # > misses some, look for a large piece of code in the loop that seldom runs. Move that
        # > code into a `func` of its own, and mark it `fast: false`. Then the loop is small enough
        # > to fit, and the rare code runs from the cartridge only when it runs.
        #
        # A game with time to spare in its frames is fine this way: the Advance is made to run code
        # straight from the cartridge. The build cannot tell how full the frames are, so the warning
        # says how to find out before it says what to change.
        #
        # Where the build measured the game, the middle of the message says how much of a
        # frame's work the loop's own code does, and gives two ways out:
        #
        # > So the loop's own code runs from the cartridge, at about two and a half times
        # > slower than it could. <In the :name scene, where a frame does the most work,
        # > that> code is about <number>% of the work of a frame. <When it matters, as above.>
        # > If it misses some, make the loop's body smaller: move code that seldom runs into a
        # > `func` of its own, and mark it `fast: false`. Or give the loop more room: mark a
        # > routine that matters less `fast: false`, or remove `fast: true` from a routine, a
        # > scene or a `save_data` record that matters less.
        #
        # Where most of the loop's code is copies of the same few lines, the message names the
        # line in place of that advice. The build writes out a `times` or `each` loop of 64
        # rounds or fewer, one copy for each round, so one loop inside another is thousands of
        # lines of code:
        #
        # > Most of that code is copies. The line at <file>:<number> is in it <number> times.
        # > The build writes out a `times` or `each` loop of 64 rounds or fewer, one copy for
        # > each round, and a method puts a copy at each call. If a `times` loop makes the
        # > copies, write `repeat(n) do |i|` in place of `n.times do |i|`. If an `each` loop
        # > makes them, write `repeat(n) do |i|` and read each item as `things[i]`. If the
        # > build then asks for a bigger room, add the `rooms:` setting that it names. If many
        # > lines call one method, move its work into a `func` and `call` it. Then the code is
        # > there once. If the code seldom runs, you can move it into a `func` and mark it
        # > `fast: false`.
        #
        # This one is hard to find without the warning. The game slows down evenly, in code
        # the author did not touch, and taking out the new code that pushed the loop over
        # makes it fast again, so the new code looks like the cost. It is not: its size is.
        # Moving the seldom-run part into a `func` marked `fast: false` is the fix.
        #
        #--
        # The game loop's body is the single most valuable thing to keep in the console's
        # quick memory — it is where nearly all of a frame's time goes, and code there runs
        # about two and a half times faster than code fetched from the cartridge. The build
        # offers it the memory first, after only what the author insisted on (`fast: true`).
        # When it does not fit, the whole frame runs from the
        # cartridge, and the game is slower by that factor for a reason nothing else in a
        # build can show.
        #
        # Why this one needs saying out loud: everything about it points the wrong way. A game
        # that gives many enemies a few dozen statements of thinking each frame can make the
        # loop's body too big to fit, and then the loop is left in the cartridge and every
        # part of the frame's work runs from there: the frame takes more than twice as long.
        # None of it is the work. Taking the thinking out puts the frame straight back, and
        # taking any one part of it out changes nothing. The symptom is a slowdown spread
        # evenly over code the author did not touch; bisecting by removing the new work finds
        # nothing, because the new work is not the cost, its presence is; and the instinct to
        # optimise what was just added is exactly wrong. The fix is one word — put the
        # thinking in a routine of its own, marked `fast: false` — and that is what the
        # message says.
        #
        # The chooser records what it passed over (see Backends::GBA::QuickMemoryPlan), so this
        # only has to read it. A build with no chooser at all (`fast_code: false`) passes
        # nothing over and says nothing.
        #
        # A loop left out is not always a frame slowed, and a build that measured its game can
        # tell the two apart. The story above is a loop whose body holds the frame's work in
        # line. A loop that only picks a scene and calls it holds almost none: the work is in
        # the routines it calls, each placed on its own, and when those take the room the loop
        # is left in the cartridge at the cost of the few instructions that are its own. Said
        # of that game, "the whole frame runs from the cartridge" is not true, and the advice
        # sends its author looking for code to move out of a loop that has none.
        #
        # So where the build measured the game, the warning says how much of a frame's work the
        # loop's own code did, even when it is a sliver, and in which scene: the
        # one whose frames do the most, which is the figure `rom.profile` prints for that scene
        # (see Diagnostics::RoutineProfile::Busiest). The loop may then have missed its place
        # because costlier routines went first, or what the author insisted on, so the advice
        # names both ways out, a smaller loop or more room for it. Where nothing was measured
        # the loop was offered the memory first after what the author insisted on and missed it
        # on size, which is the case above, and nothing better is known than what that warning
        # says.
        #++
        class FrameFromCartridge
          NAME = :frame_from_cartridge
          PLAIN_NAME = "the game loop running from the cartridge"
          TOPIC = :speed

          # What both warnings say of code left in the cartridge.
          SLOWER = "at about two and a half times slower than it could"

          # When a loop in the cartridge is worth doing anything about.
          ONLY_WHERE_FRAMES_ARE_MISSED =
            "This matters only if the game misses frames. To see if it does, and what was kept in the " \
            "#{Messages::PlainWords::QUICK_MEMORY}, run `vblank profile` on the game file. If it misses " \
            "none, leave the code as it is.".freeze

          # How many copies of one line in the loop's code make them worth naming.
          COPIES_WORTH_NAMING = 16

          # A line of the game's, as "path:number", and how many copies of it the loop's code holds.
          CopiedLine = Data.define(:line, :count)

          def initialize(placement)
            @placement = placement
          end

          def detect(program)
            frame = Cartridge::BuildRecord::FRAME_ROUTINE
            over = @placement&.passed_over&.find { |o| o.name == frame } or return []
            loop_node = program.children.find { |node| node.kind == :loop } or return []

            [Finding.new(check: NAME, severity: :warning, message: message(over, copied_line(loop_node)), node: loop_node)]
          end

          private

          # The line with the most copies in +loop_node+'s code, where lines with many copies are
          # most of that code; else nil. A line's copies are its statements of the commonest kind,
          # since one round of a written-out loop can make several statements from one line.
          def copied_line(loop_node)
            kinds_by_line = Hash.new { |lines, line| lines[line] = Hash.new(0) }
            statements = 0
            tally = lambda do |node|
              node.statement_bodies.each do |child|
                statements += 1
                kinds_by_line[child.source.to_s][child.kind] += 1
                tally.call(child)
              end
            end
            tally.call(loop_node)
            kinds_by_line.delete("")
            many = kinds_by_line.select { |_line, kinds| kinds.values.max >= COPIES_WORTH_NAMING }
            return nil unless many.values.sum { |kinds| kinds.values.sum } * 2 > statements

            line, kinds = many.max_by { |_line, each_kind| each_kind.values.max }
            CopiedLine.new(line: line, count: kinds.values.max)
          end

          def message(over, copies)
            "The game loop's body did not fit in the console's #{Messages::PlainWords::QUICK_MEMORY}. It needs " \
              "#{kilobytes(over.bytes)}, and #{kilobytes(over.room)} was free when its turn came. " \
              "#{over.measured ? measured_message(over.measured, copies) : unmeasured_message(copies)}"
          end

          # Nothing was measured: the loop is taken to be where the frame's work is.
          def unmeasured_message(copies)
            return "So the whole frame runs from the cartridge, #{SLOWER}. #{ONLY_WHERE_FRAMES_ARE_MISSED} #{copies_message(copies)}" if copies

            "So the whole frame runs from the cartridge, #{SLOWER}. The cause is not the work the loop " \
              "does. The cause is how much code is in it. #{ONLY_WHERE_FRAMES_ARE_MISSED} If it misses some, look " \
              "for a large piece of code in the loop that seldom runs. Move that code into a `func` of its own, and " \
              "mark it `fast: false`. Then the loop is small enough to fit, and the rare code runs from the " \
              "cartridge only when it runs."
          end

          # The game was measured: say what the loop's own code was of a frame, and both fixes.
          def measured_message(measured, copies)
            where = measured.scene ? "In the #{measured.scene.inspect} scene, where a frame does the most work, that" : "That"
            share = "So the loop's own code runs from the cartridge, #{SLOWER}. #{where} code is " \
                    "#{share_in_words(measured.percent)} of the work of a frame. #{ONLY_WHERE_FRAMES_ARE_MISSED}"
            return "#{share} #{copies_message(copies)}" if copies

            "#{share} If it misses some, make the loop's body smaller: " \
              "move code that seldom runs into a `func` of its own, and mark it `fast: false`. Or give the " \
              "loop more room: mark a routine that matters less `fast: false`, or remove `fast: true` from a " \
              "routine, a scene or a `save_data` record that matters less."
          end

          # The fix for a loop that is mostly copies of the same lines. The tree does not keep what
          # made the copies, so each cause is named with the fix that works for it.
          def copies_message(copies)
            "Most of that code is copies. The line at #{Messages::AuthorSource.file_and_line(copies.line)} is in it #{copies.count} times. " \
              "The build writes out a `times` or `each` loop of 64 rounds or fewer, one copy for each round, and " \
              "a method puts a copy at each call. If a `times` loop makes the copies, write `repeat(n) do |i|` " \
              "in place of `n.times do |i|`. If an `each` loop makes them, write `repeat(n) do |i|` and read " \
              "each item as `things[i]`. If the build then asks for a bigger room, add the `rooms:` setting " \
              "that it names. If many lines call one method, move its work into a `func` and `call` it. Then " \
              "the code is there once. If the code seldom runs, you can move it into a `func` and mark " \
              "it `fast: false`."
          end

          # The share as the message says it: a loop whose own code is a sliver of a frame is told so.
          def share_in_words(percent) = percent < 1 ? "under 1%" : "about #{percent.round}%"

          def kilobytes(bytes) = format("%.1fK", bytes / 1024.0)
        end
      end
    end
  end
end
