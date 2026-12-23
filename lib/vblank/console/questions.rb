# frozen_string_literal: true

module VBlank
  module Console
    # What a line of a game asks of the console it runs on: which verb's answer (Console::Answers)
    # has the words for it, what the line asks for in words of its own, and — for a verb that works
    # but has a part some consoles lack, the Color's `held` for a shoulder button it does not have —
    # whether this console has that part, read from its description.
    #
    # The question is the same for every console, so it is asked here once and every console's
    # answers read it: the build's checks before anything is made (Checks::ConsoleAnswers), and
    # each lowering, for a program handed to it straight, as a test's is (LoweringPlan). Nothing
    # else keeps a list of what a console refuses.
    #
    # It reads the steps of a program, which are the IR's, and is only asked once everything is
    # loaded, so the console module still needs nothing loaded before it.
    module Questions
      # +verb+ whose answer has the words, what the line asks for in +words+, and +can+: whether the
      # console has the part asked for, or nil where the verb's own answer decides.
      # +reason+, when given, is what the refusal says in place of the verb's whole answer.
      # +unmade+ marks a part the console's build does not make yet, which the refusal says in those
      # words, with +reason+ as what to do, rather than that the console cannot.
      Question = Data.define(:verb, :words, :can, :reason, :unmade) do
        def initialize(verb:, words:, can:, reason: nil, unmade: false) = super
      end

      # What to do about `fade ..., by:` on a console whose build does not make it yet.
      FADE_BY_CHANNEL_NOT_MADE = "To fix this, give `fade` a percentage. A game for more " \
                                 "consoles can keep `by:` for the ones that make it, chosen with " \
                                 "`built_for?`."

      # The same for a timed fade with `by_channel: true`, which is played with `fade ..., by:`.
      TIMED_FADE_BY_CHANNEL_NOT_MADE = "To fix this, remove `by_channel:`. A game for more " \
                                       "consoles can keep it for the ones that make it, chosen " \
                                       "with `built_for?`."

      # Why a fade by steps of a channel cannot be made beside a painted screen that holds colours.
      NO_COLOR_LIST_TO_STEP = "a plain `screen :bitmap` keeps a colour in every pixel, so it has no list " \
                              "of colours to move by steps. To fix this, write `screen :bitmap, " \
                              "tear_free: true`, or give the fade a percentage."

      # The same for a timed fade with `by_channel: true`, which takes no percentage.
      NO_COLOR_LIST_FOR_TIMED_FADE = "a plain `screen :bitmap` keeps a colour in every pixel, so it has no " \
                                     "list of colours to move by steps. To fix this, write `screen :bitmap, " \
                                     "tear_free: true`, or leave out `by_channel:`."

      # Why a console with no FM chip refuses a song part that plays an FM instrument.
      NO_FM_CHIP = "it has no FM chip. Only the Sega Genesis has one. To fix this, give the part a recording, " \
                   "a square wave or the wave voice, or build the game for the Sega Genesis alone."

      # A verb written in other verbs leaves no step of its own: a `pulse` is a sprite's size walked
      # every frame, an iris is the game's light closing. The steps alone would have a console
      # answer for the verb underneath, in words about a sprite that resizes or a light, which is
      # not what the author wrote. So the program notes that the verb was written
      # (IR::Nodes::Program#verbs_written), and the question is asked of that verb's own answer.
      #
      # For each: what the game asks for in words, and the verb its steps are made of, whose
      # questions a refusal of this one stands in for (Answers#refusals).
      WrittenVerb = Data.define(:words, :made_of)
      WRITTEN_VERBS = Ractor.make_shareable({
        pulse: WrittenVerb.new("This game makes a sprite grow and shrink (`pulse`)", :sprite),
        iris_out: WrittenVerb.new("This game closes a circle on the screen (`iris_out`)", :spotlight),
        iris_in: WrittenVerb.new("This game opens a circle on the screen (`iris_in`)", :spotlight),
        iris_shut?: WrittenVerb.new("This game asks whether the circle has closed (`iris_shut?`)", :spotlight),
        pixelate_out: WrittenVerb.new("This game breaks the picture into blocks over time (`pixelate_out`)", :pixelate),
        pixelate_in: WrittenVerb.new("This game brings the picture back from blocks over time (`pixelate_in`)", :pixelate),
        instrument: WrittenVerb.new("This game has an instrument (`instrument`)", :sample)
      })

      module_function

      # The Question each verb +program+ (the program's own step) notes as written asks: of that
      # verb's own answer, which decides.
      def verb_questions(program)
        (program.verbs_written || []).filter_map do |verb|
          written = WRITTEN_VERBS[verb] or next
          Question.new(verb, written.words, nil)
        end
      end

      # A cell written on the frame being drawn: a bar's is asked under the status bar's answer, a
      # plain background's under its own words, which say why the console cannot. +bars+ keeps the
      # names of each program's bars (#bar_names) for a caller asking of many cells.
      def cell_written_now_question(node, console, bars = nil)
        root = node.root
        names = bars ? (bars[root] ||= bar_names(root)) : bar_names(root)
        if names.include?(node.name)
          return Question.new(:status_bar, "This line shows a bar's cell on the frame being drawn (`now: true`)",
                              console.changes_cells_while_drawing)
        end

        Question.new(:background, "This line shows a cell of background :#{node.name} on the frame being drawn (`now: true`)",
                     console.changes_cells_while_drawing,
                     "it writes its video memory only between frames, so the cell shows on the frame after the pass. " \
                     "To fix this, take away `now: true`.")
      end

      # The names of the status bars of the program +root+.
      def bar_names(root) = root.walk.filter_map { |named| named.name if named.kind == :background && named.bar? }

      # A fade held to part of the screen, or one that counts a channel's steps (`by:`, `back_by:`).
      def fade_question(node, console)
        if node.channel_direction
          # A timed fade's own lines ask nothing: the line that wrote the fade is asked instead
          # (#timed_fade_question), so the refusal is at the game's line and names what it wrote.
          return if in_timed_fade_routine?(node)

          words = "This line fades each of red, green and blue by a number of steps " \
                  "(`#{node.channel_direction}:`)"
          return Question.new(:fade, words, false, NO_COLOR_LIST_TO_STEP) if colors_in_pixels?(node, console)

          return Question.new(verb: :fade, words: words, can: console.fades_by_channel,
                              reason: FADE_BY_CHANNEL_NOT_MADE, unmade: true)
        end

        Question.new(:fade, "This line fades part of the screen", console.blends) if node.under || node.reaches
      end

      # A timed fade by channel sets the color of its ramp to a code of its own, on the game's line.
      def timed_fade_question(node, console)
        pack = Effects::Packs::ScreenFade
        return unless node.var == pack::COLOR && node.value.kind == :int
        return unless pack::BY_CHANNEL_CODES.value?(node.value.value)
        return if in_timed_fade_routine?(node)

        words = "This line fades each of red, green and blue by a number of steps " \
                "(`by_channel: true`)"
        return Question.new(:fade, words, false, NO_COLOR_LIST_FOR_TIMED_FADE) if colors_in_pixels?(node, console)

        Question.new(verb: :fade, words: words, can: console.fades_by_channel,
                     reason: TIMED_FADE_BY_CHANNEL_NOT_MADE, unmade: true)
      end

      # Does the program of +node+ show a painted screen that holds a colour in every pixel on
      # +console+: a plain `screen :bitmap`, which is also what a game with no `screen` shows?
      def colors_in_pixels?(node, console)
        return false unless console.holds_colors_on_bitmap

        screens = node.root.walk.select { |step| step.kind == :screen }
        screens.empty? || screens.any? { |screen| screen.mode == :bitmap && !screen.buffered }
      end

      def in_timed_fade_routine?(node)
        routine = Effects::Packs::ScreenFade::ROUTINE
        node = node.parent while node && !(node.kind == :func && node.name == routine)
        !node.nil?
      end

      # The verb whose steps +verb+ is made of, or nil for a verb with steps of its own.
      def made_of(verb) = WRITTEN_VERBS[verb]&.made_of

      # The Question +node+ asks of +console+ (a Console::Description), or nil for a line that asks
      # for nothing a console could lack. +bars+ is #cell_written_now_question's.
      def question_for(node, console, bars = nil)
        case node.kind
        when :bitmap then solid_picture_question(node, console)
        when :raw then Question.new(:entry, "This line hands the Advance's processor raw instructions (`entry`)", nil)
        when :shade_outside then Question.new(:spotlight, "This game has a light (`spotlight`)", nil)
        when :sample, :play_sample then recording_question(node, console)
        when :pixelate then pixelate_question(node, console)
        when :clock then Question.new(:clock, "This line reads the clock (`clock`)", nil)
        when :draw_place then Question.new(:draw_place, "This line draws a place as a viewer sees it (`draw_place`)", nil)
        # ...and the fill under it, which a program built by hand can hold without a place
        when :fill_face then Question.new(:draw_place, "This line fills a face of a place (`draw_place`)", nil)
        when :set_clock then Question.new(:clock, "This line sets the clock (`clock.set_to`)", nil)
        # The layers' declaration, which every see-through layer is in: one whose amounts are
        # written in the program is told to the console once and has no step of its own. A
        # console that mixes only by half is asked no more here: its build says which amounts
        # it can show.
        when :layers then layers_question(node, console)
        # ...and the step that tells the console again how see-through a layer is, before each
        # frame, for an amount the game works out. Only a console that blends by any amount can.
        when :see_through
          Question.new(:layers, "This game changes how much one layer shows through another as the game runs",
                       console.blends || (console.mixes_by_half && node.added == true))
        when :set_tile
          cell_written_now_question(node, console, bars) if node.now
        when :held, :pressed, :pulled then button_question(node, console)
        when :players_connected
          Question.new(:players_connected, "This line asks how many players are connected (`players_connected`)", nil)
        when :program then program_question(node, console)
        # A fade placed under a layer, or held to part of the screen, needs a display that blends:
        # one that fades by changing its colours changes them for every layer at once (IR::Fading).
        when :fade then fade_question(node, console)
        when :set then timed_fade_question(node, console)
        when :background then background_settings_question(node, console)
        when :box_background
          if node.whole
            Question.new(:background, "This line switches a background off and on (`hide`, `show`)",
                         !console.background_box.nil?)
          else
            Question.new(:background, "This line shows a background only inside a box (`show_only_inside`)",
                         !console.background_box.nil?)
          end
        when :song
          if node.voices.any? { |part| IR::Tunes.part_kind(part) == :fm }
            Question.new(verb: :songs, words: "This game has a song part that plays an FM instrument", can: console.fm_voices.positive?,
                         reason: NO_FM_CHIP)
          elsif node.voices.any? { |part| part.events.any? { |event| IR::Tunes.glides?(event) } }
            Question.new(:songs, "This game has a recorded note that glides (`glides: true`)", console.glides_recordings)
          end
        when :affine_background
          Question.new(:background, "This line turns or resizes a background", console.turns_backgrounds?)
        when :screen
          if node.mode == :rotozoom
            Question.new(:screen, "This game has a turning screen (`screen :rotozoom`)", console.turns_backgrounds?)
          elsif node.pixel_size && node.shown_rows
            Question.new(:screen, "This game shows its pixels bigger (`pixel_size: #{node.pixel_size}`) and gives " \
                                  "up rows of the screen (`shown_rows:`)",
                         console.shows_bigger_pixels && console.gives_up_rows)
          elsif node.pixel_size
            Question.new(:screen, "This game shows its pixels bigger (`pixel_size: #{node.pixel_size}`)",
                         console.shows_bigger_pixels)
          elsif node.shown_rows
            Question.new(:screen, "This game gives up rows of the screen (`shown_rows:`)", console.gives_up_rows)
          end
        when :object
          if turns?(node)
            Question.new(:sprite, "This sprite turns or resizes (`scale`, `face_angle`, `turn`, `pulse`)",
                         console.turning_sprites)
          elsif node.in_front
            Question.new(:sprite, "This sprite is drawn in front of a background's cells marked in front (`in_front: true`)",
                         console.sprites_over_cells_in_front, console.no_sprite_over_cells_reason)
          end
        end
      end

      # A picture whose own `image` was told `first_color_solid: true`: what a background told so
      # asks, and answered the same way.
      def solid_picture_question(node, console)
        return unless node.declared_first_color_solid

        Question.new(:background, "Picture :#{node.name} shows its list's first colour at place 0 " \
                                  "(`first_color_solid: true`)", console.background_colour_zero_drawn)
      end

      # What a background asks of the console by its settings: held above a row, and, from the data
      # pack, cells drawn in front of the sprites or each bank's first colour at place 0. Where it
      # asks more than one, the first this console cannot do is the question.
      def background_settings_question(node, console)
        questions = []
        if node.above_row
          questions << Question.new(:background, "This background shows only above a row (`above_row:`)",
                                    console.holds_background_above_row)
        end
        if node.cells_in_front?
          questions << Question.new(:background, "Background :#{node.name} draws some of its cells in front of the sprites " \
                                                 "(`cells_in_front: true`)", console.cells_in_front)
        end
        if node.first_color_solid
          questions << Question.new(:background, "Background :#{node.name} shows each bank's first colour at place 0 of its " \
                                                 "tiles (`first_color_solid: true`)", console.background_colour_zero_drawn)
        end
        questions.find { |question| question.can == false } || questions.first
      end

      # What the program's own settings ask: how many players it takes, and the main volume it names
      # (`enable_sound main_volume:`, kept on the program since it is said once for the whole game). A
      # line answers one question, so where both are asked the one this console cannot do is it.
      def program_question(program, console)
        most = program.max_players
        questions = []
        questions << Question.new(:held, "This game takes up to #{most} players (`players:`)", most <= console.controllers) if most && most > 1
        if program.main_volume
          questions << Question.new(:enable_sound, "This game sets the main volume of all its sound (`enable_sound main_volume:`)",
                                    console.sets_main_volume)
        end
        questions.find { |question| question.can == false } || questions.first
      end

      # A recording, and the part of playing one that only a console that mixes them can do
      # (Console::Description#mixes_recordings): one that plays them as recorded, a sample at a
      # time, has no way to shape one, since its loudness is all or nothing. Looping one, or
      # reading it at another note, it does by where and how fast it reads.
      def recording_question(node, console)
        if node.kind == :sample && node.envelope && !node.envelope.plain?
          Question.new(:sample, "This recording has a shape (`envelope:`)", console.mixes_recordings)
        else
          Question.new(:sample, "This game plays a recording", nil)
        end
      end

      # The screen in blocks, and the part of it a console whose blocks reach only its backgrounds
      # cannot do (Console::Description#sprites_in_blocks): the sprites in blocks too. A line that
      # leaves them as drawn (`sprites: false`) asks only what the verb's own answer decides.
      def pixelate_question(node, console)
        if node.keeps_sprites || console.sprites_in_blocks != false
          Question.new(:pixelate, "This line shows the screen in blocks (`pixelate`)", nil)
        else
          Question.new(:pixelate, "This line shows the sprites in blocks too (`pixelate` with no `sprites: false`)", false)
        end
      end

      # The button a line reads, and then the controller. `player: :any` asks nothing of a console
      # with one controller: that one is every controller it has, and every one connected.
      def button_question(node, console)
        has_button = button?(node.button, console)
        player = node.player
        if has_button && player.is_a?(Integer) && player > 1
          controller = player == 2 ? "the second controller" : "controller #{player}"
          return Question.new(:held, "This line reads #{controller} (`player: #{player}`)", player <= console.controllers)
        end

        Question.new(:held, "This line reads the #{node.button.inspect} button", has_button)
      end

      # The layers' declaration asks for a display that mixes one layer into another, and for a
      # layer that takes what is behind it away (`subtract: true`), one that can subtract. A
      # console that mixes none is refused for the first, which says all it needs to.
      def layers_question(node, console)
        return if node.see_through.empty?

        mixes = console.blends || console.mixes_by_half
        unless mixes && node.see_through.any?(&:subtract)
          return Question.new(:layers, "This game shows one layer through another (`transparency:`)", mixes)
        end

        Question.new(:layers, "This game takes what is behind a layer away from it (`subtract: true`)",
                     console.subtracts_behind)
      end

      # Whether +console+ has the button +button+ names; any button at all, every console has.
      def button?(button, console) = button == IR::Buttons::ANY || console.buttons.include?(button)

      # A sprite turns or resizes when its angle or its size is anything but the one it is drawn
      # at: upright, as drawn (Build#object's defaults).
      def turns?(obj)
        !(obj.angle.kind == :int && obj.angle.value.zero? && obj.scale.kind == :int && obj.scale.value == IR::Build::SCALE_ONE)
      end
    end
  end
end
