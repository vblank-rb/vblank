# frozen_string_literal: true

require VBlank.root.join("lib/vblank/ir/modes").to_s
require VBlank.root.join("lib/vblank/ir/stacking").to_s

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error for a screen that shows more backgrounds at one time than the console can stack.
        # A background past the count would not be drawn at all, which looks like a mistake in the
        # art, so the build stops and names both counts:
        #
        # > <The scene :name, or This game> shows <number of backgrounds> at one time (<names>).
        # > The <console> shows <number of backgrounds> at one time
        #
        # To fix this, show no more than the console's number on one screen. On a console that
        # can show a status bar or a background kept above a row as an extra layer, the message
        # offers that too.
        #
        # A console that turns and resizes backgrounds has fewer scrolling ones beside a
        # background that turns, and only so many that turn:
        #
        # > Background :<name> turns or resizes. Beside a background that turns, the <console>
        # > shows <number of backgrounds> at one time.
        #
        # > <The scene :name, or This game> turns or resizes <number> backgrounds at one time
        # > (<names>). The <console> can turn <number of backgrounds> at one time. To fix this, turn
        # > <number of backgrounds>, and let the others scroll.
        #
        # Each scene is counted on its own, because scenes take turns with the layers. So a game
        # with scenes can also move a background into a scene that has room. A game drawn only on
        # a bitmap screen has no layers to run out of.
        #
        # `screen :rotozoom` has one layer. A background declared outside the scenes is put up one
        # time, so there is a warning where a scene puts up its own and nothing brings it back:
        #
        # > On the <console>, `screen :rotozoom` has one layer. Background :<name> is declared
        # > outside the scenes, and the scene :<name> declares background :<name>.
        #
        #--
        # More background layers than the console can stack.
        #
        # A console stacks so many tile layers, and one that can turn a layer arranges them
        # one of two ways: the Advance has four that scroll and none that turn, or two that
        # scroll plus one that turns and resizes (Console::Description#backgrounds and the
        # two beside it). Nothing in a program picks between them — a background turns
        # because the program turns it, and the build reads the arrangement off that. So a
        # game that turns a layer trades scrolling ones for it, and a game that declares
        # more than the arrangement holds has a layer with nowhere to go. A console that
        # turns nothing, such as the Color, refuses the turning itself
        # (Checks::ConsoleAnswers), so here it is asked only about the layers that scroll.
        #
        # A layer with nowhere to go is simply not drawn, which reads as a bug in the
        # art rather than as a budget. So this refuses the program and names both
        # counts.
        #
        # Why it is a guardrail and not only the lowering's business. The rule is a
        # fact about the console, knowable from the program the moment it is written.
        # Left in the lowering it reached only a game that built a cartridge — and a
        # game's own tests run on the headless interpreter, because that is fast and
        # needs no emulator. So the author got a green suite and, later and from a
        # backend they were not working in, a failed build. Both backends now come
        # here, and so does the build before either of them, so all three refuse the
        # same programs in the same words.
        #
        # Two refusals, in the order that diagnoses best. A program with two turning
        # backgrounds AND too many scrolling ones is told about the second turner
        # first: cutting a scrolling layer would not save it, and the arrangement it
        # was counted against is not one the console has anyway.
        #++
        class TooManyBackgroundLayers
          NAME = :too_many_background_layers
          PLAIN_NAME = "more backgrounds than the console stacks"
          TOPIC = :backgrounds

          def detect(program)
            # A `background` on a bitmap screen is stamped into that screen's one picture
            # where it is declared and is not a layer afterwards, so a program with no
            # tile screen anywhere has no layers to run out of however many it writes.
            return [] unless Modes.draws_with_tiles?(program)

            # Every count here is one screenful at a time, never across the whole program.
            # The console spends a layer while something is being drawn, so what has to fit
            # is what can be on screen together — and two scenes that take turns never are.
            # A game with four scrolling backgrounds in each of two scenes asks for four
            # layers, twice, and fits; so do two scenes that each turn a background of their
            # own. See IR::Stacking#screenfuls, which the lowering allocates from, so the
            # two cannot disagree about which programs fit.
            modes = Modes.resolve(program)
            console = program.described_console
            screenfuls = Stacking.screenfuls(program)
            screenfuls.each do |screenful|
              found = screenful_finding(screenful, modes, console)
              return [found] if found
            end
            Array(hidden_outside_finding(screenfuls, modes, console))
          rescue Modes::Conflict
            # One drawing routine reached from two screens. That error names it, and
            # until it is fixed there is no telling which screen a background is on.
            []
          end

          # Why the layers are refused, or nil when they fit. The two backends come
          # through here, so one rule and one wording serve the build and both of them.
          def refusal_message(program)
            detect(program).first&.message
          end

          private

          # What is wrong with one screen, or nil when it fits.
          #
          # The two refusals are in the order that diagnoses best. A screen with two turning
          # backgrounds AND too many scrolling ones is told about the second turner first:
          # cutting a scrolling layer would not save it, and the arrangement it was counted
          # against is not one the console has anyway.
          def screenful_finding(screenful, modes, console)
            sharing = console.turns_backgrounds? ? screenful.turning_on_tiled_screen(modes) : []
            if sharing.size > console.turning_backgrounds
              return error_finding(sharing.last, too_many_turning_message(sharing, screenful.scene, console))
            end

            # How many scrolling ones fit depends on whether this screen holds a turning
            # layer, because that is what decides which arrangement the console is put in as
            # the screen is set up.
            room = console.scrolling_backgrounds(turning: sharing.any?)
            # A status bar is counted where it is one of the layers, and not where the console
            # keeps it a layer of its own (Checks::TooManyStatusBars counts those).
            scrolling = screenful.scrolling
            scrolling = scrolling.reject(&:bar?) unless console.bar_is_a_background
            held = held_on_own_layer(scrolling, console)
            scrolling = scrolling.reject { |bg| bg.equal?(held) }
            return nil if scrolling.size <= room

            # The layer blamed is the first one with nowhere to go, so the author is sent to
            # a line that really is past the end rather than to the stack's first layer,
            # which fits.
            error_finding(scrolling[room], too_many_scrolling_message(scrolling, sharing, held, screenful.scene, console))
          end

          # A background outside the scenes that a scene on the turning screen covers for good, or
          # nil. A background a routine puts up is left alone, since the next call puts it up
          # again. So is one that a change of screen puts back: the way out of the only scene on
          # the turning screen is such a change. A warning, since a game that shows the outside one
          # first and never goes back to it plays right.
          def hidden_outside_finding(screenfuls, modes, console)
            return nil unless console.turning_backgrounds == 1

            turning_screens = screenfuls.select { |each| each.scene && modes.mode_of(each.scene) == Modes::AFFINE }
            return nil unless turning_screens.size > 1 || !modes.crosses_display_systems?

            turning_screens.each do |screenful|
              outside = screenful.turning.find { |bg| declared_once_on_turning_screen?(bg, modes) }
              own = screenful.turning.find { |bg| bg.scene && bg.name != outside&.name }
              next unless outside && own

              message = hidden_outside_message(outside, own, console)
              return Finding.new(check: NAME, severity: :warning, node: outside, message: message)
            end
            nil
          end

          def declared_once_on_turning_screen?(background, modes)
            background.scene.nil? && background.parent&.kind == :program && modes.mode_at(background) == Modes::AFFINE
          end

          def hidden_outside_message(outside, own, console)
            "On the #{console.title}, `screen :rotozoom` has one layer. Background :#{outside.name} is " \
              "declared outside the scenes, and the scene :#{Modes.strip_scene_prefix(own.scene)} declares " \
              "background :#{own.name}. Each of them needs that layer. After :#{own.name} goes up, " \
              ":#{outside.name} does not come back. If the game must show :#{outside.name} again, declare it " \
              "in each scene that shows it."
          end

          # The one background of the screen that goes on a layer beyond the count, or nil. A
          # console with such a layer (Console::Description#layer_for_held_rows: the Super
          # Nintendo's third layer of mode 1, four colours a tile) keeps there a background shown
          # on some rows only, a status bar or one kept above a row, beside its two others. Only
          # one fits it, so a second such background on the screen is counted with the rest.
          def held_on_own_layer(scrolling, console)
            return nil unless console.layer_for_held_rows

            scrolling.find(&:held_to_rows?)
          end

          def error_finding(node, message)
            Finding.new(check: NAME, severity: :error, node: node, message: message)
          end

          def too_many_turning_message(turning, scene, console)
            most = console.turning_backgrounds
            "#{screen_subject(scene)} turns or resizes #{turning.size} backgrounds at one time " \
              "(#{name_list(turning)}). The #{console.title} can turn #{background_count_words(most)} at " \
              "one time. To fix this, turn #{background_count_words(most)}, and let the " \
              "others scroll.#{move_turner_hint(scene)}"
          end

          # The way out a game with scenes has: scenes take turns, so a background turned in
          # one of them stops counting against the others. Said about the turning one here,
          # where #move_into_scene_hint below is about a scrolling one — pointing at the wrong one is
          # advice that cannot be followed.
          def move_turner_hint(scene)
            return "" unless scene

            " Each scene turns its own, so you can also move a background that turns into " \
              "the scene that turns it."
          end

          def too_many_scrolling_message(scrolling, sharing, held, scene, console)
            return scrolling_limit_message(scrolling, held, scene, console) if sharing.empty?

            scrolling_beside_turner_message(scrolling, sharing.first, scene, console)
          end

          def scrolling_limit_message(scrolling, held, scene, console)
            most = scrolling_count_words(console.backgrounds, console)
            "#{scrolling_count_sentence(scrolling, scene, console)} The #{console.title} shows #{most} at one time" \
              "#{beside_held_words(held)}. To fix this, show #{most}.#{held_layer_hint(held, console)}" \
              "#{move_into_scene_hint(scene)}"
          end

          # The background already on the console's layer beyond the count, named after the count
          # so that the author can see why it is not in the list.
          def beside_held_words(held)
            return "" unless held
            return " beside the status bar :#{held.name}" if held.bar?

            " beside :#{held.name}, the background that the game keeps above a row"
          end

          # The way out a console with a layer beyond the count has, where nothing is on it yet:
          # a background shown on some rows only goes there (#held_on_own_layer).
          def held_layer_hint(held, console)
            return "" if held || !console.layer_for_held_rows

            " Or make one of them a status bar (`status_bar`). Or keep one above a row (`above_row:`). " \
              "The #{console.title} can show one background of these two kinds as a third background. " \
              "The tiles of that background must show 3 colours or fewer."
          end

          def scrolling_beside_turner_message(scrolling, turner, scene, console)
            most = scrolling_count_words(console.backgrounds_beside_turning, console)
            room = console.backgrounds
            "Background :#{turner.name} turns or resizes. Beside a background that turns, the " \
              "#{console.title} shows #{most} at one time. #{scrolling_count_sentence(scrolling, scene, console)} " \
              "To fix this, show #{most}. Or stop turning :#{turner.name}. " \
              "Then #{scrolling_count_words(room, console)} #{room == 1 ? 'fits' : 'fit'}.#{move_into_scene_hint(scene)}"
          end

          def background_count_words(count) = "#{count} background#{'s' unless count == 1}"

          # A count of backgrounds that pan, said as "scrolling" only on a console where some
          # other kind turns: on one that turns nothing, every background scrolls.
          def scrolling_count_words(count, console)
            console.turns_backgrounds? ? "#{count} scrolling background#{'s' unless count == 1}" : background_count_words(count)
          end

          # What the count is about, said plainly, because the number only makes sense
          # beside it: a game can have many more backgrounds than this, as long as no one
          # screen shows too many. A game that declares no scenes shows everything at once,
          # so for that one the screenful is the game and saying so would only puzzle.
          def scrolling_count_sentence(scrolling, scene, console)
            "#{screen_subject(scene)} shows #{scrolling_count_words(scrolling.size, console)} at one time " \
              "(#{name_list(scrolling)})."
          end

          def screen_subject(scene) = scene ? "The scene :#{Modes.strip_scene_prefix(scene)}" : "This game"

          # The way out a game with scenes has and a game without does not: scenes take
          # turns, so scenery moved into one of them stops counting against the others.
          def move_into_scene_hint(scene)
            return "" unless scene

            " Each scene gets its own layers, so you can also move a background into a " \
              "scene that has room."
          end

          def name_list(nodes) = nodes.map { |node| ":#{node.name}" }.join(", ")
        end
      end
    end
  end
end
