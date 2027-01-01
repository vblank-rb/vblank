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
      # +part+ names the part of the verb the line asks for (Answers::PARTS), where the answer can
      # limit it on its own: a refused Limit refuses the line, and its words are what is said.
      Question = Data.define(:verb, :words, :can, :reason, :part) do
        def initialize(verb:, words:, can:, reason: nil, part: nil)
          if !can.nil? && part.nil?
            raise ArgumentError, "a question that asks whether the console has something must name its part: #{words}"
          end

          Answers::PARTS.fetch(part) if part
          super
        end
      end

      # Why a fade by steps of a channel cannot be made beside a painted screen that holds colours.
      NO_COLOR_LIST_TO_STEP = "a plain `screen :bitmap` keeps a colour in every pixel, so it has no list " \
                              "of colours to move by steps. To fix this, write `screen :bitmap, " \
                              "tear_free: true`, or give the fade a percentage."

      # The same for a timed fade with `by_channel: true`, which takes no percentage.
      NO_COLOR_LIST_FOR_TIMED_FADE = "a plain `screen :bitmap` keeps a colour in every pixel, so it has no " \
                                     "list of colours to move by steps. To fix this, write `screen :bitmap, " \
                                     "tear_free: true`, or leave out `by_channel:`."

      # Why a console with no main volume refuses a game that names one for it.
      NO_MAIN_VOLUME = "its sound chips have no main volume. To fix this, give the volume by console and name " \
                       "only consoles that have one, as in `sound: { main_volume: { gba: 0.5 } }`."

      # Why a console with no FM chip refuses a song part that plays an FM instrument.
      NO_FM_CHIP = "it has no FM chip. Only the Sega Genesis has one. To fix this, give the part a recording, " \
                   "a square wave or the wave voice, or build the game for the Sega Genesis alone."

      # The consoles whose hardware turns a background and whose build does not make it yet. Their
      # descriptions count the turning layer, and an empty `screen :rotozoom` builds there.
      TURNING_BACKGROUND_NOT_MADE = %i[ps1].freeze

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
        instrument: WrittenVerb.new("This game has an instrument (`instrument`)", :sample),
        fog: WrittenVerb.new("This game fades a place into fog (`fog`)", :draw_place),
        canvas: WrittenVerb.new("This game has a picture it paints as it runs (`canvas`)", :tiles),
        tile_pictures: WrittenVerb.new("This game has tiles that take turns through pictures (`tile_pictures`)", :tiles),
        save_var: WrittenVerb.new("This game saves a number (`save_var`)", nil),
        save_data: WrittenVerb.new("This game saves a record (`save_data`)", nil),
        save_list: WrittenVerb.new("This game has a list of things to save (`save_list`)", nil),
        saves_keep_everything: WrittenVerb.new("This game checks that its saves keep everything (`saves_keep_everything`)", nil)
      })

      # The written verbs that declare or set something the game has wherever the line is, in a
      # routine no run calls too. Any other does its work only where its line runs.
      DECLARING_VERBS = %i[instrument fog canvas tile_pictures save_var save_data save_list].freeze

      module_function

      # The Question each verb +program+ (the program's own step) notes as written asks: of that
      # verb's own answer, which decides.
      def verb_questions(program)
        asked = (program.verbs_written || []).filter_map do |verb|
          written = WRITTEN_VERBS[verb] or next
          Question.new(verb, written.words, nil)
        end
        asked << fogged_pictures_question if fog_over_pictures?(program)
        asked
      end

      def fogged_pictures_question
        Question.new(verb: :fog, words: "This game fades a face with a picture into fog", can: nil, part: :fog_over_pictures)
      end

      # Does a line that draws a place into fog show a picture that is not one plain color?
      def fog_over_pictures?(program) = !fogged_picture_line(program).nil?

      # The first line that draws a place into fog with a picture that is not one plain color on
      # it, or nil.
      def fogged_picture_line(program)
        fogged = program.walk.select { |node| node.kind == :draw_place && node.fog }
        return if fogged.empty?

        names = fogged.flat_map { |node| node.pictures.to_a }.uniq
        pictured = program.walk.select { |node| node.kind == :bitmap && names.include?(node.name) && !IR::Fog.one_color_of(node) }
                          .map(&:name)
        fogged.find { |node| node.pictures.to_a.any? { |name| pictured.include?(name) } }
      end

      # The line +question+, one of #verb_questions of +program+, is about, which a refusal names:
      # +program+ itself where it is about no one line.
      def line_asking(program, question)
        (fogged_picture_line(program) if question.part == :fog_over_pictures) || program
      end

      # Why a console that writes its video memory between frames cannot show a cell at once.
      CELL_WAITS_FOR_THE_BLANK = "it writes its video memory only between frames, so the cell shows on the frame after " \
                                 "the pass. To fix this, take away `now: true`."

      # A cell written on the frame being drawn: a bar's is asked under the status bar's answer, a
      # plain background's under its own words, which say why the console cannot. +bars+ keeps the
      # names of each program's bars (#bar_names) for a caller asking of many cells.
      def cell_written_now_question(node, console, bars = nil)
        root = node.root
        names = bars ? (bars[root] ||= bar_names(root)) : bar_names(root)
        if names.include?(node.name)
          return Question.new(verb: :status_bar, words: "This line shows a bar's cell on the frame being drawn (`now: true`)",
                              can: console.changes_cells_while_drawing, part: :written_now, reason: CELL_WAITS_FOR_THE_BLANK)
        end

        Question.new(verb: :background, words: "This line shows a cell of background :#{node.name} on the frame being drawn (`now: true`)",
                     can: console.changes_cells_while_drawing, part: :written_now, reason: CELL_WAITS_FOR_THE_BLANK)
      end

      # The names of the status bars of the program +root+.
      def bar_names(root) = root.walk.filter_map { |named| named.name if named.kind == :background && named.bar? }

      # A fade held to part of the screen, or one that counts a channel's steps (`by:`, `back_by:`)
      # beside a painted screen that keeps a colour in every pixel.
      def fade_question(node, console)
        if node.channel_direction
          # A timed fade's own lines ask nothing: the line that wrote the fade is asked instead
          # (#timed_fade_question), so the refusal is at the game's line and names what it wrote.
          return if in_timed_fade_routine?(node) || !colors_in_pixels?(node, console)

          words = "This line fades each of red, green and blue by a number of steps " \
                  "(`#{node.channel_direction}:`)"
          return Question.new(verb: :fade, words: words, can: false, reason: NO_COLOR_LIST_TO_STEP, part: :channel_steps)
        end

        return unless node.under || node.reaches

        Question.new(verb: :fade, words: "This line fades part of the screen", can: console.blends, part: :part_of_screen)
      end

      # A timed fade by channel sets the color of its ramp to a code of its own, on the game's line.
      def timed_fade_question(node, console)
        pack = Effects::Packs::ScreenFade
        return unless node.var == pack::COLOR && node.value.kind == :int
        return unless pack::BY_CHANNEL_CODES.value?(node.value.value)
        return if in_timed_fade_routine?(node) || !colors_in_pixels?(node, console)

        words = "This line fades each of red, green and blue by a number of steps " \
                "(`by_channel: true`)"
        Question.new(verb: :fade, words: words, can: false, reason: NO_COLOR_LIST_FOR_TIMED_FADE, part: :channel_steps)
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

      # Whether +verb+ is asked wherever it is written (DECLARING_VERBS).
      def declares?(verb) = DECLARING_VERBS.include?(verb)

      # The Question +node+ asks of +console+ (a Console::Description), or nil for a line that asks
      # for nothing a console could lack. +bars+ is #cell_written_now_question's.
      def question_for(node, console, bars = nil)
        case node.kind
        when :bitmap then node.shares ? see_through_face_question : solid_picture_question(node, console)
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
          Question.new(verb: :layers, words: "This game changes how much one layer shows through another as the game runs",
                       can: console.blends || (console.mixes_by_half && node.added == true), part: :changing_amount,
                       reason: changing_amount_reason(console))
        when :set_tile
          cell_written_now_question(node, console, bars) if node.now
        when :held, :pressed then button_question(node, console)
        # A missing button, or a second controller, is asked first: that is the bigger wall.
        when :pulled
          asked = button_question(node, console)
          asked.can ? Question.new(:pulled, "This line reads how far a button is pulled (`pulled`)", nil) : asked
        when :rumble then Question.new(:rumble, "This line rumbles the controller (`rumble`)", nil)
        # The same steps copy a sprite's picture, which each lowering refuses in words of its own.
        when :copy_tiles, :copy_owed_tiles
          if node.copies_background_tiles?
            words = "This game has tiles painted from a list (`tiles from:` an Array)"
            Question.new(verb: :tiles, words: words, can: nil, part: :painted_array)
          end
        when :set_tile_block
          Question.new(verb: :background, can: nil, part: :cell_block,
                       words: "This line writes a block of cells at once (`fill_tiles`, `fill_cells`, `restore_cells`)")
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
            Question.new(verb: :background, words: "This line switches a background off and on (`hide`, `show`)",
                         can: !console.background_box.nil?, part: :hide_and_show,
                         reason: "this build does not make that yet. To fix this, take away `hide` and `show`.")
          else
            Question.new(verb: :background, words: "This line shows a background only inside a box (`show_only_inside`)",
                         can: !console.background_box.nil?, part: :show_only_inside,
                         reason: "it cannot hide its background outside a box. To fix this, take away `show_only_inside`.")
          end
        when :song
          if node.voices.any? { |part| IR::Tunes.part_kind(part) == :fm }
            Question.new(verb: :songs, words: "This game has a song part that plays an FM instrument", can: console.fm_voices.positive?,
                         reason: NO_FM_CHIP, part: :fm_part)
          elsif node.voices.any? { |part| part.events.any? { |event| IR::Tunes.glides?(event) } }
            Question.new(verb: :songs, words: "This game has a recorded note that glides (`glides: true`)",
                         can: console.glides_recordings, part: :glides)
          end
        when :affine_background
          Question.new(verb: :background, words: "This line turns or resizes a background",
                       can: console.turns_backgrounds? && !TURNING_BACKGROUND_NOT_MADE.include?(console.name),
                       part: :turning_background)
        when :screen
          if node.mode == :rotozoom
            Question.new(verb: :screen, words: "This game has a turning screen (`screen :rotozoom`)",
                         can: console.turns_backgrounds?, part: :turning_screen)
          elsif node.pixel_size && node.shown_rows
            Question.new(verb: :screen, words: "This game shows its pixels bigger (`pixel_size: #{node.pixel_size}`) and gives " \
                                               "up rows of the screen (`shown_rows:`)",
                         can: console.shows_bigger_pixels && console.gives_up_rows,
                         part: console.shows_bigger_pixels ? :given_up_rows : :bigger_pixels)
          elsif node.pixel_size
            Question.new(verb: :screen, words: "This game shows its pixels bigger (`pixel_size: #{node.pixel_size}`)",
                         can: console.shows_bigger_pixels, part: :bigger_pixels)
          elsif node.shown_rows
            Question.new(verb: :screen, words: "This game gives up rows of the screen (`shown_rows:`)",
                         can: console.gives_up_rows, part: :given_up_rows)
          end
        when :object
          if turns?(node)
            Question.new(verb: :sprite, words: "This sprite turns or resizes (`scale`, `face_angle`, `turn`, `pulse`)",
                         can: console.turning_sprites, part: :turning)
          elsif node.in_front
            in_front_question(console)
          end
        when :picture_groups then Question.new(:picture_groups, "This game has groups of pictures (`picture_groups`)", nil)
        when :sprite_tiles then Question.new(:sprite_tiles, "This game has a set of sprite tiles it loads (`sprite_tiles`)", nil)
        end
      end

      # A sprite told `in_front: true`. On a console with no cells in front of the sprites there is
      # nothing for it to be over, so what it asks is the background's.
      def in_front_question(console)
        words = "This sprite is drawn in front of a background's cells marked in front (`in_front: true`)"
        return Question.new(verb: :background, words: words, can: false, part: :cells_in_front) unless console.cells_in_front

        Question.new(verb: :sprite, words: words, can: console.sprites_over_cells_in_front, part: :in_front)
      end

      # A one-color picture of a see-through face (Nodes::Bitmap's shares).
      def see_through_face_question
        Question.new(verb: :draw_place, words: "This face of a place is see-through (`transparency:`, `shows:`)",
                     can: nil, part: :see_through_faces)
      end

      # A picture whose own `image` was told `first_color_solid: true`: what a background told so
      # asks, and answered the same way.
      def solid_picture_question(node, console)
        return unless node.declared_first_color_solid

        Question.new(verb: :background, words: "Picture :#{node.name} shows its list's first colour at place 0 " \
                                          "(`first_color_solid: true`)",
                     can: console.draws_solid_first_colour, part: :solid_first_color)
      end

      # What a background asks of the console by its settings: from the data pack, cells drawn in
      # front of the sprites or each bank's first colour at place 0, and held above a row. Where it
      # asks more than one, the first this console cannot do is the question, so a setting of the
      # pack's is named before the row.
      def background_settings_question(node, console)
        questions = []
        questions << Question.new(:status_bar, "This game has a status bar (`status_bar`)", nil) if node.bar?
        if node.cells_in_front?
          questions << Question.new(verb: :background, words: "Background :#{node.name} draws some of its cells in front of the sprites " \
                                                              "(`cells_in_front: true`)",
                                    can: console.cells_in_front, part: :cells_in_front)
        end
        if node.first_color_solid
          questions << Question.new(verb: :background, words: "Background :#{node.name} shows each bank's first colour at place 0 of its " \
                                                              "tiles (`first_color_solid: true`)",
                                    can: console.draws_solid_first_colour, part: :solid_first_color)
        end
        if node.above_row
          questions << Question.new(verb: :background, words: "This background shows only above a row (`above_row:`)",
                                    can: console.holds_background_above_row, part: :above_row,
                                    reason: "this build does not make that yet. To fix this, take away `above_row:`.")
        end
        # One question a background, the first it is refused for. A refusal lifted to prove it is
        # passed over, so the next one the background meets is still asked.
        refused = questions.find { |question| question.can == false && !Answers.refusal_lifted?(question.verb, question.part) }
        refused || questions.first
      end

      # What the program's own settings ask: how many players it takes, and the main volume it names
      # (`sound: { main_volume: }`, kept on the program since it is said once for the whole game). A
      # line answers one question, so where both are asked the one this console cannot do is it.
      def program_question(program, console)
        most = program.max_players
        questions = []
        if most && most > 1
          questions << Question.new(verb: :held, words: "This game takes up to #{most} players (`players:`)",
                                    can: most <= console.controllers, part: :more_controllers,
                                    reason: more_controllers_reason(console))
        end
        if program.main_volume
          questions << Question.new(verb: :"sound:", words: "This game sets the main volume of all its sound (`sound: { main_volume: }`)",
                                    can: console.sets_main_volume, part: :main_volume, reason: NO_MAIN_VOLUME)
        end
        questions.find { |question| question.can == false } || questions.first
      end

      # A recording, and the part of playing one that only a console that mixes them can do
      # (Console::Description#mixes_recordings): one that plays them as recorded, a sample at a
      # time, has no way to shape one, since its loudness is all or nothing. Looping one, or
      # reading it at another note, it does by where and how fast it reads.
      def recording_question(node, console)
        if node.kind == :sample && node.envelope && !node.envelope.plain?
          Question.new(verb: :sample, words: "This recording has a shape (`envelope:`)",
                       can: console.mixes_recordings, part: :shaped_recording)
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
          Question.new(verb: :pixelate, words: "This line shows the sprites in blocks too (`pixelate` with no `sprites: false`)",
                       can: false, part: :sprites_in_blocks)
        end
      end

      # The button a line reads, and then the controller. `player: :any` asks nothing of a console
      # with one controller: that one is every controller it has, and every one connected.
      def button_question(node, console)
        has_button = button?(node.button, console)
        player = node.player
        if has_button && player.is_a?(Integer) && player > 1
          controller = player == 2 ? "the second controller" : "controller #{player}"
          return Question.new(verb: :held, words: "This line reads #{controller} (`player: #{player}`)",
                              can: player <= console.controllers, part: :more_controllers,
                              reason: more_controllers_reason(console))
        end

        Question.new(verb: :held, words: "This line reads the #{node.button.inspect} button", can: has_button,
                     part: :missing_button, reason: missing_button_reason(node.button))
      end

      def missing_button_reason(button)
        lacked = case button
                 when :l, :r then "shoulder buttons"
                 when :x, :y then "X or Y button"
                 else "#{button.inspect} button"
                 end
        "it has no #{lacked}. To fix this, read a button it has."
      end

      # This reason and the two below are the question's own and not a table's
      # Limit: a Limit refuses its part on a line the console can play too, and these parts are
      # asked of lines it plays.
      def more_controllers_reason(console)
        return "it has one controller. To fix this, take out `player:` and `players:`." if console.controllers == 1

        "it reads #{console.controllers} controllers at most. " \
          "To fix this, ask for no more than #{console.controllers} players."
      end

      def changing_amount_reason(console)
        unless console.blends || console.mixes_by_half
          return "it cannot show one layer through another. " \
                 "To fix this, take out `transparency:`, `shows:` and `shows_behind:`."
        end

        amounts = console.name == :ps1 ? "set amounts" : "half"
        "it mixes one layer into another only by #{amounts}, and cannot change that while the game runs. " \
          "To fix this, write the amount as a number."
      end

      # The layers' declaration asks for a display that mixes one layer into another, and for a
      # layer that takes what is behind it away (`subtract: true`), one that can subtract. A
      # console that mixes none is refused for the first, which says all it needs to.
      def layers_question(node, console)
        return if node.see_through.empty?

        mixes = console.blends || console.mixes_by_half
        unless mixes && node.see_through.any?(&:subtract)
          return Question.new(verb: :layers, words: "This game shows one layer through another (`transparency:`)",
                              can: mixes, part: :see_through)
        end

        Question.new(verb: :layers, words: "This game takes what is behind a layer away from it (`subtract: true`)",
                     can: console.subtracts_behind, part: :subtract)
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
