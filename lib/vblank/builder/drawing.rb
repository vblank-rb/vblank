# frozen_string_literal: true

module VBlank
  class Builder
    # Drawing and the screen
    #
    # `screen` chooses what kind of screen the game draws on. A bitmap screen is a canvas you put
    # colour on, with `pixel`, `fill_rect`, `clear_screen` and the others. A tiled screen is made
    # of tile and sprite layers, which is how most games are drawn. Coordinates are pixels from the
    # top left of the screen. `fade`, `tint`, `pixelate`, `spotlight` and `camera` change how the
    # whole picture is shown without redrawing it, so they cost the same however much is on screen.
    #
    # ```ruby picture=still
    # VBlank.game "PAINT", consoles: %i[gba] do
    #   screen :bitmap
    #   # the night sky
    #   clear_screen rgb(3, 4, 7)
    #   # the ground
    #   fill_rect 72, 112, 96, 16, rgb(6, 10, 5)
    #   # a house, and its door
    #   fill_rect 96, 64, 48, 48, :orange
    #   fill_rect 112, 88, 16, 24, rgb(10, 4, 2)
    #   stars = [[80, 40], [104, 32], [150, 44]]
    #   stars.each do |x, y|
    #     fill_rect x, y, 3, 3, :yellow
    #   end
    #   halt
    # end
    # ```
    #
    # ```ruby
    # screen :bitmap
    # clear_screen :blue
    # fill_rect 40, 40, 60, 30, :red
    # pixel 120, 80, :white
    # ```
    #--
    # The screen's size is the console's the game is built for (Builder#console), never one
    # console's numbers written here. A concern of Builder, mixed in so these stay flat DSL verbs.
    #++
    module Drawing
      # The screens {#screen} knows by name: a pixel canvas, tile and sprite layers (most
      # games), and one background that turns and resizes with no scrolling ones. How each is
      # set up on a console is its lowering's business. The tear-proof double-buffered screen
      # isn't a separate name here: it's `screen :bitmap, tear_free: true`.
      SCREEN_NAMES = %i[bitmap tiled rotozoom].freeze  # :nodoc:

      # Gives how wide the screen is, in pixels, as a plain Ruby number while the game is built.
      #
      # It is 240 on a Game Boy Advance and 160 on a Game Boy Color. A game written for both lays
      # itself out from `screen_width` and `screen_height` instead of from numbers for one screen,
      # so that the same block builds for either.
      #
      # ```ruby
      # paddle_x = screen_width - 12
      # draw_text "PONG", :center, screen_height / 4, :white
      # ```
      #
      # On a screen of big pixels (`screen :bitmap, pixel_size: 2`) these are the size of the small
      # picture, which is what the game draws in. Where the game asks for a screen of its own size
      # (`screen :bitmap, size: [320, 200]`), they are what this build gave: that size on a
      # computer's build, and the console's own screen on a cartridge.
      #--
      # A later line that changes the size (`screen :bitmap, size:` or `pixel_size:`) is refused
      # rather than leave this verb laid out for another screen. `screen_width` reads it this way,
      # and so does every verb that centres, clips or checks against the screen as it is built.
      #++
      def screen_width = read_screen_size(:screen_width)[0]

      # Gives how tall the screen is, in pixels, as a plain Ruby number while the game is built. It
      # is 160 on a Game Boy Advance and 144 on a Game Boy Color. See `screen_width`.
      def screen_height = read_screen_size(:screen_height)[1]

      # A color written by name or as "#rrggbb" is read at its line, so a name that is no color is
      # refused there, not as the cartridge is made.
      private def refuse_unknown_color!(color)
        Graphics::Color.resolve(color) if color.nil? || color.is_a?(Symbol) || color.is_a?(String)
      end

      # The screen's size, [width, height], as a verb named +verb+ lays itself out by it: noted, so
      # a later line that changes the size (`screen :bitmap, size:` or `pixel_size:`) is refused
      # rather than leave this verb laid out for another screen. `screen_width` reads it this way,
      # and so does every verb that centres, clips or checks against the screen as it is built.
      private def read_screen_size(verb)
        @screen_size_read ||= verb
        console.screen_size
      end

      # Chooses what kind of screen the game draws on.
      #
      # ```ruby
      # screen :bitmap          # a pixel canvas
      # screen :tiled           # tile and sprite layers
      # ```
      #
      # `:bitmap` is a canvas you put colour on. `:tiled` is made of tile and sprite layers, which
      # is how most games are drawn. `:rotozoom` is one background that turns and resizes, with no
      # scrolling ones. The number of tile layers a `:tiled` screen has is not written here. The
      # console lays its tile layers out two ways: four that scroll, or two that scroll plus one
      # that turns and resizes. A game gets the second exactly when it turns a background, with
      # `background(...).rotate!` or `.scale`, so the build reads the arrangement off what was
      # declared. Declaring more scrolling layers than the arrangement holds is an error that names
      # both numbers, and a layer is never left undrawn quietly.
      #
      # A screen can be tear-proof. With `tear_free: true`, `screen :bitmap` is drawn to a hidden
      # page and shown all at once, so the picture can never tear no matter how much you draw. It
      # costs some colour range, because a 256-colour palette is built from the colours you use, so
      # it is a choice you make: plain `screen :bitmap` stays direct-colour.
      #
      # ```ruby
      # screen :bitmap, tear_free: true
      # screen :bitmap, tear_free: true, colors: imported.colors   # colours that came with the art
      # screen :bitmap, tear_free: true, late: 40                  # a late page shown at once, if the tear is in the top quarter
      # screen :bitmap, tear_free: true, late: :show_now, pace: 30 # a game at thirty that does not drop to twenty
      # screen :bitmap, tear_free: true, pixel_size: 2             # a first-person view drawn at half size
      # screen :bitmap, shown_rows: 32...192                       # a view 160 rows high
      # screen :bitmap, size: [320, 200]
      # ```
      #
      # `backdrop:` is the colour shown wherever nothing is drawn. It can be the name of a `colors`
      # list, which the backdrop then follows. Whatever the game tells the list to hold with
      # `recolor`, the backdrop shows its first colour, on the same frame as everything else drawn
      # with the list. That is how a console game's own fade takes the backdrop with the picture.
      # It can also be a slot of colours of the data pack, or one bank of it, and is then the
      # colour the slot holds first: the colour the original's own screen shows wherever none of
      # its tiles draws. A scene's own `screen` line takes it.
      #
      # ```ruby
      # colors :screen_colors, [:navy, :white, :gray]
      # screen :tiled, backdrop: :screen_colors
      # recolor :screen_colors, color_walk(:screen_colors, from: :black), showing: step
      #
      # scene(:logos) do
      #   screen :tiled, backdrop: pack[:logo_colors]
      #   background :logos, tiles: pack[:logo_video], map: pack[:logo_map], colors: pack[:logo_colors], across: 32
      # end
      # ```
      #
      # * `mode` - `:bitmap`, `:tiled` or `:rotozoom`. A raw number for the Advance's display
      #   register is also accepted, for full control.
      # * `tear_free:` - `true` for a screen that never tears.
      # * `colors:` - which colours the screen shows, instead of letting the framework work them
      #   out from the ones you name. You want this only when your pictures come from somewhere
      #   that already decided, such as art imported from another game or a paint program, whose
      #   pixels are numbers that pick out of its table. Give the colours in that table's order and
      #   the pictures line up. You still write colour names, and a colour that is not in the list
      #   is an error.
      # * `late:` - what a tear-free screen does with a page the game finished too late for the
      #   break between pictures it was meant for. `:wait` (the default) waits for the next break,
      #   so it never tears, but a frame a little late then costs a whole frame, and a game at sixty
      #   drops to thirty. `:show_now` shows such a page as soon as it is done, which can tear on
      #   those frames. A row number from 0 to 159 shows it at once only while the screen is still
      #   drawing above that row, where a tear is least seen, and waits otherwise. It is set for each
      #   `screen`, so a scene can allow it while the game plays and forbid it on a menu.
      # * `pace:` - the pictures a second the game aims for, which sets what late means: 60 (the
      #   default), 30, 20 or 15. A page is late when it misses the break that rate aims at.
      # * `backdrop:` - the colour shown wherever nothing is drawn.
      # * `backdrop_place:` - which colour of a list or a data pack slot the backdrop shows. The
      #   default is the first.
      # * `pixel_size:` - 2 shows each pixel of a painted screen twice as wide and twice as tall.
      #   The game draws a picture half the screen's width and height, and the console shows it
      #   filling the screen. Everything the game draws costs a quarter of what it did, at a chunkier
      #   look. It is the whole game's, so it goes on the game's first `screen` line, before
      #   anything reads the screen's size, and every later screen is a painted one too.
      # * `shown_rows:` - gives up the rows of a painted screen outside a range: the picture stops
      #   early, and those rows show black. A console that can copy to its video memory only while
      #   it is not drawing has those rows to copy in as well as the gap between pictures, so a
      #   picture that changes a lot each pass arrives sooner. It is the whole game's, like
      #   `pixel_size:`.
      # * `size:` - the size the game would like its screen to be, `[width, height]`. A computer's
      #   build, the desktop program, the web page or the Ruby file, gives it. A console gives its
      #   own fixed screen, and nothing is refused there. `screen_width` and `screen_height` answer
      #   what this build gave, so a game lays itself out from them. It is the whole game's.
      #--
      # See Backends::GBA::Drawing#tiled_dispcnt for the arrangement. The tear-proof double-buffered
      # screen is not a separate name here: the IR and backend call it "buffered". `backdrop:` that
      # follows a list is ColorLists#followed_backdrop_list; from the pack it is
      # DataPacks#pack_backdrop_color, or DataPacks#pack_backdrop_in_start_file in a build that
      # reads its pack as the game starts. `rom.profile` counts the pages `late:` showed at once.
      #++
      def screen(mode, tear_free: false, colors: nil, late: :wait, pace: 60, backdrop: nil, backdrop_place: nil,
                 pixel_size: 1, shown_rows: nil, size: nil, allow_crowded_rows: false)
        DSL::Condition.refuse_as_option!(:screen, :tear_free, tear_free)
        DSL::Condition.refuse_as_option!(:screen, :allow_crowded_rows, allow_crowded_rows)
        case mode
        when Symbol
          unless SCREEN_NAMES.include?(mode)
            raise ArgumentError, "unknown screen mode: #{mode}. Known: #{SCREEN_NAMES.join(', ')}"
          end
        when Integer
          # a raw REG_DISPCNT value — passed through untouched
        else
          raise ArgumentError,
                "screen needs a Symbol (a name like :bitmap) or an Integer (a raw register value). " \
                "Got #{mode.class}."
        end

        if tear_free && mode != :bitmap
          raise ArgumentError,
                "tear_free: true works only with `screen :bitmap`. It enables the tear-proof " \
                "double-buffered screen. #{mode.inspect} does not support it."
        end

        apply_crowded_rows!(allow_crowded_rows, mode)
        # Remember the mode by name so `sprite` knows which kind to make (a bitmap
        # screen draws sprites in software; a tiled screen uses the console's sprite
        # hardware). A raw register value doesn't map to a friendly name, so it leaves
        # the mode unnamed.
        apply_screen_size!(size, mode)
        size_said = apply_pixel_size!(pixel_size, mode)
        rows_kept = apply_shown_rows!(shown_rows, mode)
        @screen_line_written = true
        @scene_screen_line_written = true if @scene_laid_out
        @screen_mode = mode if mode.is_a?(Symbol)
        @tile_screen_written = true if IR::Modes::TILE_SCREENS.include?(mode)
        @tear_free = tear_free
        late_rows = resolve_late_pages(late, tear_free)
        if backdrop.is_a?(DSL::PackSlot)
          refuse_backdrop_on_painted_screen!(mode)
          # A build that leaves its pack out keeps where the colour is in the pack, not the colour.
          backdrop_from_file = (pack_backdrop_in_start_file(backdrop, backdrop_place) if pack_left_out?)
          backdrop = backdrop_from_file ? nil : pack_backdrop_color(backdrop, backdrop_place)
          backdrop_place = nil
        end
        followed = followed_backdrop_list(backdrop, backdrop_place, mode)
        node = record(Build.screen(mode, buffered: tear_free, colors: resolve_screen_colors(colors, tear_free),
                                         late: late_rows, late_pace: resolve_late_pace(pace, late_rows),
                                         backdrop: followed ? followed.color : resolve_backdrop(backdrop, mode),
                                         pixel_size: size_said, backdrop_from_file: backdrop_from_file,
                                         shown_rows: rows_kept))
        record_shown_screen(node)
        @backdrop_list = followed.with(screen: node) if followed
        node
      end

      # `allow_crowded_rows: true` on any `screen` line allows such rows for the whole game
      # (Program#crowded_rows_allowed).
      private def apply_crowded_rows!(allowed, mode)
        return unless allowed

        unless mode == :tiled
          raise ArgumentError, "`allow_crowded_rows:` works only with `screen :tiled`, whose sprites the console " \
                               "draws. To fix this, move it to that `screen` line."
        end
        @program.crowded_rows_allowed = true
      end

      # The most pixels a side a screen of the game's own can be. Each runtime keeps a whole picture
      # as a number a pixel and the interpreter compares it every pass, so four million pixels is
      # far past any screen a game draws, and a pixel's place stays well inside a 32-bit index.
      MOST_SCREEN_SIDE = 2048  # :nodoc:

      # The screen size the game asks for (`screen :bitmap, size: [320, 200]`), checked on every
      # build and given where the build gives one: a computer's build that makes no cartridge
      # (Builder#initialize's +screen_as_asked+). There the program carries it (Program#screen_size)
      # and the builder lays the game out on it from this line on, which is why nothing may have
      # read the screen's size before it. A console's build keeps its own screen and refuses
      # nothing more, so one game file builds for both.
      #
      # Why per game and not per scene: the runtime's picture, the window and the interpreter's
      # screen are made once, as the game starts, and a game reads its size as a number while it is
      # built. A size per scene would need both to change as a scene arrives.
      #
      # Why only a painted screen: a computer's painted screen is a picture of any size, and every
      # verb on it clips to the screen it was given. A tiled screen's layers, its status bar and its
      # sprites have only been made for a console's screen so far.
      private def apply_screen_size!(size, mode)
        refuse_unpainted_screen_with_asked_size!(mode) if @screen_size_asked
        return if size.nil?

        unless size.is_a?(Array) && size.length == 2 && size.all? { |side| side.is_a?(Integer) && side.between?(1, MOST_SCREEN_SIDE) }
          raise ArgumentError, "`size: #{size.inspect}` is not a screen size. Give the width and the height in " \
                               "pixels, each from 1 to #{MOST_SCREEN_SIDE}, like `size: [320, 200]`."
        end
        unless mode == :bitmap
          raise ArgumentError, "`size:` works only with `screen :bitmap`. To fix this, write " \
                               "`screen :bitmap, size: #{size.inspect}`."
        end
        return apply_scene_screen_size!(size) if @scene_laid_out

        if @screen_line_written || @building_scene || @building_routine
          raise ArgumentError, "`size:` must be on the game's first `screen` line, outside any scene. It sets the " \
                               "size of the screen for the whole game. To fix this, move size: to that line."
        end
        if @screen_size_read
          raise ArgumentError, "The game reads the screen's size (`#{@screen_size_read}`) before `screen :bitmap, size: #{size.inspect}`. " \
                               "size: can change the screen, so the size that the game read can be wrong. To fix " \
                               "this, put the `screen` line first."
        end

        @screen_size_asked = size
        return unless @screen_as_asked

        @program.screen_size = size
        @console = @program.described_console
      end

      # A scene's own size (`screen :bitmap, size: [240, 160]` on the scene's screen line), in a game
      # whose first screen line asked the size of the whole picture. A computer's build lays the
      # scene out on it and shows that much of the top left of the picture, in the middle of the
      # window (#record_shown_screen); a console keeps its own screen. Every scene's size fits inside
      # the game's, which is the picture's and the window's.
      #
      # Why the picture stays the game's size: the runtimes, the window, the interpreter's screen and a
      # saved state each hold one picture made as the game starts. A scene of a smaller size draws
      # into the top left of it and is shown on its own, so nothing is made again as a scene arrives,
      # and every build draws the same pixels.
      #
      # Why on the scene's first screen line: `screen_width` is a number while the game is built, and
      # inside a scene's block it answers the scene's size from this line on (Builder#emit_bodies puts
      # the game's back after each routine). A routine built outside every scene answers the game's.
      private def apply_scene_screen_size!(size)
        whole = @screen_size_asked
        unless whole
          raise ArgumentError, "A scene asks `size: #{size.inspect}`, and the game asks no size. A scene's size " \
                               "must fit inside the game's. To fix this, give the game's size on its first `screen` " \
                               "line, like `screen :bitmap, size: [320, 200]`."
        end
        unless size[0] <= whole[0] && size[1] <= whole[1]
          raise ArgumentError, "A scene asks `size: #{size.inspect}`, and the game's screen is #{whole.join('×')}. " \
                               "A scene's size must fit inside the game's. To fix this, make the scene's size " \
                               "smaller, or the game's bigger."
        end
        if @scene_screen_line_written
          raise ArgumentError, "`size:` must be on the scene's first `screen` line. To fix this, move size: to that line."
        end
        if @screen_size_read
          raise ArgumentError, "The scene reads the screen's size (`#{@screen_size_read}`) before `screen :bitmap, " \
                               "size: #{size.inspect}`. size: can change the screen, so the size that the scene read " \
                               "can be wrong. To fix this, put the `screen` line first in the scene."
        end
        refuse_size_big_pixels_cannot_fill!(size, @program.pixel_size || 1)

        @scene_sizes_asked = true
        @console = @program.described_console_at(size) if @screen_as_asked
      end

      # Does the scene routine +routine+ end on a screen drawn from tiles, which shows what it
      # declares as layers? Asked once every body is built.
      def tiled_screen_shows?(routine) # :nodoc:
        IR::Modes::TILE_SCREENS.include?(@routine_end_screens[routine])
      end

      # A background painted outside every scene scrolls on a screen drawn from tiles. A game with
      # none has nothing for the scroll to move.
      private def refuse_painted_background_changes!
        refused = @painted_changes.to_a.reject { |routine, _refusal| tiled_screen_shows?(routine) }
        refuse_lines_together(refused.map { |_routine, refusal| ArgumentError.new(refusal) })
        raise ArgumentError, @painted_scroll if @painted_scroll && !@tile_screen_written
      end

      # Stops the build for +errors+, each a line found refused once every line was read. The
      # plain Ruby compiler names them all (RubyCompiler::PerFrameVerbs#refuse_lines_together).
      private def refuse_lines_together(errors)
        raise errors.first unless errors.empty?
      end

      # In a game whose scenes have sizes of their own, a scene with no screen line is refused, on
      # every build. Such a scene shows the screen whichever scene ran before it left, so no size it
      # could be laid out on is the one it shows. Checked once every routine is built.
      private def refuse_scene_without_screen_line!
        return unless @scene_sizes_asked && @scenes_without_screen_line&.any?

        names = @scenes_without_screen_line.map { |name| ":#{name}" }.join(", ")
        which = @scenes_without_screen_line.one? ? "the scene #{names} has" : "the scenes #{names} have"
        raise ArgumentError, "This game gives scenes screens of different sizes, and #{which} no " \
                             "`screen` line. Such a scene shows the screen of the scene before it, so its size is " \
                             "not known. To fix this, start each scene with `screen :bitmap`, and add size: where " \
                             "the scene has a size of its own."
      end

      # ON a computer's build of a game that asks a size, what +node+ (a screen line) shows: the size
      # the builder now lays out on (the scene's own, or the game's), on the node for the runtime to
      # show, and in a variable the framework keeps (Program::SHOWN_SCREEN_VARIABLE) for every reader
      # of the running game to read and the checked runs to hold to the interpreter.
      private def record_shown_screen(node)
        return unless @screen_as_asked && @program.screen_size

        node.shown_size = console.screen_size
        @shown_screen ||= var(IR::Nodes::Program::SHOWN_SCREEN_VARIABLE, 0)
        @shown_screen.write_value(IR::Nodes::Program.shown_screen_number(*console.screen_size))
      end

      # A screen of +size+ is refused where pixels +pixel_size+ across cannot fill it whole.
      private def refuse_size_big_pixels_cannot_fill!(size, pixel_size)
        return unless size.any? { |side| (side % pixel_size).nonzero? }

        raise ArgumentError, "`size: #{size.inspect}` cannot be shown with `pixel_size: #{pixel_size}`. " \
                             "Each pixel of the game is a square of #{pixel_size}×#{pixel_size}, so the width and the " \
                             "height must be multiples of #{pixel_size}. To fix this, give a size such as " \
                             "`size: #{size.map { |side| [side - (side % pixel_size), pixel_size].max }.inspect}`."
      end

      # A game that asks a size of screen shows every one of its screens through the painted screen.
      private def refuse_unpainted_screen_with_asked_size!(mode)
        return if mode == :bitmap

        raise ArgumentError, "This game says `size: #{@screen_size_asked.inspect}`, and this line asks for " \
                             "`screen #{mode.inspect}`. In a game that asks a size of screen, every screen must be " \
                             "`screen :bitmap`. To fix this, use `screen :bitmap` here, or remove size:."
      end

      # Sets the game's pixel size on the program and the builder's console, and returns it as the
      # screen node keeps it: nil for one. It is the whole game's, so it is set once, on the game's
      # first screen line, and the program carries it (Program#pixel_size). From that line on the
      # builder lays the game out on the small screen the console description then answers, which
      # is why nothing may have read the screen's size before it.
      private def apply_pixel_size!(size, mode)
        refuse_unpainted_screen_with_big_pixels!(mode) if @program.pixel_size
        return nil if size == 1

        unless Console::Description::PIXEL_SIZES.include?(size)
          raise ArgumentError, "`pixel_size: #{size.inspect}` is not a size the screen can show. Use 1 (the " \
                               "default) or 2."
        end
        unless mode == :bitmap
          raise ArgumentError, "`pixel_size: #{size}` works only with `screen :bitmap`. A screen of tiles cannot " \
                               "show its pixels bigger. To fix this, write `screen :bitmap, pixel_size: #{size}`."
        end
        if @screen_line_written || @building_scene
          raise ArgumentError, "`pixel_size: #{size}` must be on the game's first `screen` line, outside any " \
                               "scene. It sets the size of the screen for the whole game. To fix this, move " \
                               "pixel_size: to that line."
        end
        if @screen_size_read
          raise ArgumentError, "The game reads the screen's size (`#{@screen_size_read}`) before `screen :bitmap, pixel_size: #{size}`. " \
                               "pixel_size: makes the screen smaller, so the size that the game read is wrong. To " \
                               "fix this, put the `screen` line first."
        end

        refuse_size_big_pixels_cannot_fill!(@screen_size_asked, size) if @screen_size_asked

        @program.pixel_size = size
        @console = @program.described_console
        size
      end

      # Sets the rows the game's picture shows on the program, and returns them as the screen node
      # keeps them: [first, past], or nil for every row. Like the pixel size it is the whole game's,
      # set once on the game's first screen line (Program#shown_rows).
      #
      # In a game that asks a size of screen the rows are counted on the screen asked for, so the
      # range is checked the same way on every build, and each build keeps the rows of its own
      # screen: a console whose screen is shorter shows those of the range it has, every row where
      # the range reaches past its last. The game cannot read the height before this line, since
      # `size:` must come first, so this is what lets one file name rows for every build.
      private def apply_shown_rows!(rows, mode)
        refuse_unpainted_screen_with_shown_rows!(mode) if @program.shown_rows
        return nil if rows.nil?

        given = console.screen_height
        height = @screen_size_asked ? @screen_size_asked[1] / (@program.pixel_size || 1) : given
        unless rows.is_a?(Range) && rows.begin.is_a?(Integer) && rows.end.is_a?(Integer)
          raise ArgumentError, "`shown_rows: #{rows.inspect}` is not a range of rows. To fix this, give the first " \
                               "row and the row after the last, like `shown_rows: 32...192`."
        end
        first = rows.begin
        past = rows.exclude_end? ? rows.end : rows.end + 1
        if first.negative? || past > height
          raise ArgumentError, "`shown_rows: #{rows.inspect}` goes past the screen. The screen has rows 0 to " \
                               "#{height - 1} (#{height} rows). To fix this, keep the range inside them."
        end
        if past <= first
          raise ArgumentError, "`shown_rows: #{rows.inspect}` shows no row. To fix this, give a range that holds " \
                               "one row or more, like `shown_rows: 32...192`."
        end
        unless mode == :bitmap
          raise ArgumentError, "`shown_rows:` works only with `screen :bitmap`. To fix this, write " \
                               "`screen :bitmap, shown_rows: #{rows.inspect}`."
        end
        if @screen_line_written || @building_scene
          raise ArgumentError, "`shown_rows:` must be on the game's first `screen` line, outside any scene. It " \
                               "sets the rows of the screen for the whole game. To fix this, move shown_rows: " \
                               "to that line."
        end
        if first >= given
          raise ArgumentError, "`shown_rows: #{rows.inspect}` shows no row of the #{console.title}'s screen. That " \
                               "screen has #{given} rows, and this build cannot give the #{height} rows that the " \
                               "game asks for. To fix this, start the range above row #{given}."
        end
        past = [past, given].min
        return nil if first.zero? && past == given

        @program.shown_rows = [first, past]
      end

      # A game that gives up rows shows every one of its screens through the painted screen.
      private def refuse_unpainted_screen_with_shown_rows!(mode)
        return if mode == :bitmap

        raise ArgumentError, "This game says `shown_rows:`, and this line asks for `screen #{mode.inspect}`. In " \
                             "a game that gives up rows, every screen must be `screen :bitmap`. To fix this, " \
                             "use `screen :bitmap` here, or remove shown_rows:."
      end

      # A game of big pixels shows every one of its screens through the painted screen.
      private def refuse_unpainted_screen_with_big_pixels!(mode)
        return if mode == :bitmap

        raise ArgumentError, "This game says `pixel_size: #{@program.pixel_size}`, and this line asks for " \
                             "`screen #{mode.inspect}`. In a game with big pixels, every screen must be " \
                             "`screen :bitmap`. To fix this, use `screen :bitmap` here, or remove pixel_size:."
      end

      # The colour a screen shows wherever nothing is drawn, as the IR keeps it: nil for a screen
      # that names none, which shows the game's (black, the colour every screen has shown there
      # before, unless the game's own `screen` names another). A painted screen draws every pixel, so
      # it has nowhere to show one.
      private def resolve_backdrop(backdrop, mode)
        return nil if backdrop.nil?

        refuse_backdrop_on_painted_screen!(mode)
        if backdrop.is_a?(Symbol) && !Graphics::Color::PRESETS.key?(backdrop)
          raise ArgumentError, "`screen ... backdrop: :#{backdrop}` names no color and no list of colors. " \
                               "To fix this, give a color name such as :blue, or declare the list first with " \
                               "`colors :#{backdrop}, [...]`."
        end

        Graphics::Color.resolve(backdrop) & 0x7FFF
      end

      private def refuse_backdrop_on_painted_screen!(mode)
        return unless mode == :bitmap

        raise ArgumentError, "`screen :bitmap` says backdrop:. A bitmap screen draws every pixel. No backdrop " \
                             "shows on it. To fill the screen with a color, use clear_screen."
      end

      # The breaks a pass may take and be on time, as the IR keeps them: nil for one.
      private def resolve_late_pace(pace, late_rows)
        breaks = IR::LatePages::PACES[pace]
        unless breaks
          raise ArgumentError, "pace: #{pace.inspect} is not a rate the screen can keep. Use 60, 30, 20 or 15 " \
                               "pictures a second."
        end
        if late_rows.nil? && breaks != 1
          raise ArgumentError, "pace: works only with late:. A screen that waits for every page has no late " \
                               "page to measure. To use pace:, add late: :show_now or a row."
        end
        breaks == 1 ? nil : breaks
      end

      # The rows a late page may still be shown at once above, as the IR keeps them: nil to
      # wait, the screen's height for :show_now, since every row is above that, else the row the game named.
      private def resolve_late_pages(late, tear_free)
        return nil if late == :wait
        unless tear_free
          raise ArgumentError, "late: works only with `screen :bitmap, tear_free: true`. Only that screen keeps a " \
                               "finished page to show. To use late:, add tear_free: true."
        end
        return console.screen_height if late == :show_now
        return late if late.is_a?(Integer) && (0...console.screen_height).cover?(late)

        raise ArgumentError, "late: #{late.inspect} is not a setting. Use :wait (the default), :show_now, or a " \
                             "row from 0 to #{console.screen_height - 1}."
      end

      # How many pictures this screen keeps. A tear-free screen keeps two and shows
      # them in turn, so a change drawn once reaches only one of them; a plain screen
      # keeps one, so a change drawn once is done. This is the number of times a
      # picture that is drawn and then left alone has to be painted (Packs::RedrawOnChange).
      # A Game Boy Color and a DOS program keep one page even then (Console::Description's painted_pages),
      # and the second paint there only draws the same picture again.
      # Introspection behind `redraw_on_change`: how many pictures the chosen screen keeps. A game reads none of this.
      def screen_pages = @tear_free ? 2 : 1  # :nodoc:

      # Keeps everything the block draws inside one part of the screen.
      #
      # What falls outside is cut off and not covered up. Those pixels are never worked out, so the
      # drawing costs what fits and not what was asked for.
      #
      # ```ruby
      # inside 0, 0, 240, 128 do
      #   # ...the game...
      # end
      # draw_the_status_bar   # this is outside it, so it draws
      # ```
      #
      # It is what a game with a panel wants: a strip of world with a row of numbers under it, a map
      # beside it, or a letterboxed cut scene. Without it the world is drawn over the whole screen
      # and the panel painted on top, and everything under the panel was drawn for nothing. In a
      # first-person view, where a near wall is drawn taller than the screen, that is most of a near
      # wall.
      #
      # It clips and does not move. A pixel drawn at (10, 10) is at (10, 10) whatever area is in
      # force, so an area can be put round drawing that already works. The edges are settled while
      # you write the game, because where a panel goes is part of how a screen is laid out and not
      # something a game works out as it runs. Areas do not nest inside each other.
      #
      # * `x` and `y` - the top left corner.
      # * `w` and `h` - the width and height in pixels.
      def inside(x, y, w, h, &block)
        raise ArgumentError, "inside needs a block: inside(x, y, w, h) { ... }" unless block

        [["x", x], ["y", y], ["w", w], ["h", h]].each do |name, value|
          next if value.is_a?(Integer)

          raise ArgumentError,
                "`inside` needs edges settled while you build. Got #{name}: #{Messages::PlainWords.words_for_given(value)}. " \
                "Where a part of the screen is belongs to how the screen is laid out, not to " \
                "something the game works out as it runs."
        end
        if @inside_area
          raise ArgumentError,
                "`inside` cannot go inside another `inside`. One area is in force at a time. " \
                "Close the one you are in, or give this one the edges you want."
        end

        @inside_area = [x, y, w, h]
        push_container(Build.inside(x, y, w, h)) { run_block(&block) }
      ensure
        @inside_area = nil
      end

      # Draws a single pixel on a bitmap screen.
      #
      # ```ruby
      # pixel 120, 80, :red
      # ```
      #
      # * `x` - across, from 0 at the left edge.
      # * `y` - down, from 0 at the top edge.
      # * `c` - the colour: a name, a hex string such as `"#00FF00"`, or a colour from `rgb`.
      def pixel(x, y, c)
        refuse_unknown_color!(c)
        x = DSL::Value.whole(x)
        y = DSL::Value.whole(y)
        validate_coords!(x, y)
        record(Build.pixel(DSL::Value.node_for(x), DSL::Value.node_for(y), c))
        ensure_var(x)
        ensure_var(y)
      end

      # Fills a rectangle with one colour on a bitmap screen.
      #
      # A place and size written in the game are drawn by a fill made for them, and a rectangle wide
      # enough uses the console's fast fill, so a big one costs little. Any of the four that
      # the game works out as it runs, such as a variable or a calculation, makes it the rectangle
      # `draw_rect_at` draws. A game need not know which verb is which.
      #
      # ```ruby
      # fill_rect 50, 50, 30, 20, rgb(31, 31, 0)
      # ```
      #
      # * `x` and `y` - the top left corner.
      # * `w` and `h` - the width and height in pixels.
      # * `c` - the fill colour.
      def fill_rect(x, y, w, h, c)
        refuse_unknown_color!(c)
        record_fixed_or_runtime_rect(:fill_rect, x, y, w, h, c) { |*fixed| Build.fill_rect(*fixed, c) }
      end

      # Clears the whole screen to one colour.
      #
      # It is much faster than drawing pixel by pixel. Paint a field that does not change once,
      # before the game loop.
      #
      # ```ruby
      # clear_screen :blue
      # ```
      #
      # * `c` - the colour.
      #--
      # One DMA transfer fills all of video memory.
      #++
      def clear_screen(c)
        refuse_unknown_color!(c)
        record(Build.clear_screen(c))
      end

      # Moves the visible window over the whole picture.
      #
      # `camera 0, 0` shows it as drawn, and any other offset slides everything on screen at once.
      # Nothing is redrawn. The picture stays where it is and the window moves, so this costs the
      # same however much is on screen. Where the window falls outside the picture there is nothing
      # to show, and the backdrop appears along that edge, which is why a shake keeps its offset
      # small.
      #
      # ```ruby
      # camera hero.x - 120, hero.y - 80
      # ```
      #
      # On a tiled screen there is no one picture to slide. The camera moves every background and
      # every sprite by the same amount. The game's own numbers never change: a sprite's `x` is
      # still where the game put it, and Sprite#blocked_by still reads the world. Past a
      # background's edge shows what a scroll there shows. A status bar and the letters of
      # `draw_text` and `draw_number` stay where they are, as the part of the screen that holds the
      # score, and so does a sprite declared `fixed: true`, and a turning background, which turns
      # about a point of the screen and moves by a scroll of its own. The sprites of an Array of
      # things `drawn_as` pictures move too: `fixed: true` is for one `sprite`, so none of an
      # Array's can stay still.
      #
      # In a game with both kinds of screen there is still one camera, and it moves whichever
      # screen is up, each in that screen's own way. Where one screen left it is where the next
      # one finds it.
      #
      # * `x` - the window's left edge, in pixels.
      # * `y` - the window's top edge, in pixels.
      #--
      # On a tiled screen each background's scroll registers get the camera added to wherever the
      # game scrolled it, and each sprite is placed that far the other way. It is written in the gap
      # between frames with the scrolls, so a background and a sprite move on the same frame. Every
      # lowering already writes a background's scroll and places its sprites, so each does this its
      # own way (see #finalize_tiled_camera).
      #++
      def camera(x, y)
        x = DSL::Value.whole(x)
        y = DSL::Value.whole(y)
        node = record(Build.camera(x: DSL::Value.node_for(x), y: DSL::Value.node_for(y)))
        ensure_var(x)
        ensure_var(y)
        node
      end

      # The two variables that keep where the game's own `camera` lines leave the camera, and the
      # two that keep the offset added to it (#emit_camera_offset), across then down. Only a game
      # with both has them.
      GAME_CAMERA_VARS = %i[__game_camera_x __game_camera_y].freeze  # :nodoc:
      CAMERA_OFFSET_VARS = %i[__camera_offset_x __camera_offset_y].freeze  # :nodoc:

      # The two variables a tiled screen's camera is kept in, across then down. Only a game
      # that moves the camera and has a tiled screen has them, so every other builds as it did.
      TILED_CAMERA_VARS = %i[__camera_x __camera_y].freeze  # :nodoc:
      # In a game with a tiled screen and another kind: 1 while the tiled one is up.
      CAMERA_ON_TILES = :__camera_on_tiles  # :nodoc:
      # In such a game with a turning screen too, how far sprites are placed back, across then
      # down: the camera while the tiled screen is up, and nought otherwise.
      SPRITE_CAMERA_VARS = %i[__camera_sprites_x __camera_sprites_y].freeze  # :nodoc:

      private

      # Shows the picture +x+, +y+ pixels from where the game's own camera is, until the next
      # offset, and leaves the game's camera where it is: a screen shake. In a game with no
      # `camera` of its own, that is from the corner.
      def emit_camera_offset(x, y)
        node = camera(x, y)
        (@camera_offsets ||= {}.compare_by_identity)[node] = true
      end

      # Add each offset of the camera (#emit_camera_offset) to where the game's own `camera`
      # lines leave it, once the whole program is built. Each kind of line keeps its numbers and
      # then shows the sum, so either may run first in a pass. A game with no `camera` of its own
      # has nowhere to add to, so each offset is the camera, as recorded.
      def finalize_camera_offsets
        return unless @camera_offsets

        offsets, own = @program.walk.select { |node| node.kind == :camera }.partition { |node| @camera_offsets.key?(node) }
        return if own.empty?

        [*GAME_CAMERA_VARS, *CAMERA_OFFSET_VARS].each do |var|
          at_boot(Build.set(var, Build.int(0)))
          ensure_var(var)
        end
        own.each { |node| show_camera_sum(node, GAME_CAMERA_VARS) }
        offsets.each { |node| show_camera_sum(node, CAMERA_OFFSET_VARS) }
      end

      # +node+, a `camera` statement, kept in the two variables +kept+, then showing the game's
      # camera and the offset added together.
      private def show_camera_sum(node, kept)
        across, down = kept
        sets = [Build.set(across, node.x), Build.set(down, node.y)]
        node.x, node.y = GAME_CAMERA_VARS.zip(CAMERA_OFFSET_VARS).map do |game, offset|
          Build.binop(:+, Build.var_ref(game), Build.var_ref(offset))
        end
        replace_statement_with(node, *sets, node)
      end

      # Move everything on a tiled screen by the camera, once the whole program is built (see
      # #camera), in a game with a tiled screen. Each `camera` sets the two
      # variables the camera is kept in. Every sprite the console places is placed the
      # camera's distance the other way. Each background's scroll write then adds the camera
      # to the game's own scroll (Builder#finalize_background_scrolls), which makes one for a
      # background the game never scrolled. The camera's numbers are read where the sprite and
      # the scroll are placed, in the gap between frames, so both show the same frame's camera.
      #
      # Decided over the whole game rather than at the `camera` line, because the line that
      # moves the camera for a shake is in a routine every scene runs, built before anything
      # knows which screen is up when it runs.
      #
      # A game with a screen of another kind too keeps each `camera` for that screen, run only
      # while the tiled screen is not the one up (#switch_camera_with_screens). Its sprites are
      # still placed back by the camera itself, whatever screen is up: they are placed at the wait
      # before the tiled screen comes up, while a painted one, which shows none of them, is still
      # up. A turning screen's window moves the sprites it shows, so a game with one too keeps how
      # far they are placed back in SPRITE_CAMERA_VARS, nought unless tiles are up.
      def finalize_tiled_camera
        cameras = @program.walk.select { |node| node.kind == :camera }
        return if cameras.empty? || !tiled_screen?

        @tiled_camera = TILED_CAMERA_VARS
        @camera_on_both = !every_screen_tiled?
        @sprite_camera = @camera_on_both && turning_screen? ? SPRITE_CAMERA_VARS : @tiled_camera
        [*@tiled_camera, *@sprite_camera].uniq.each do |var|
          at_boot(Build.set(var, Build.int(0)))
          ensure_var(var)
        end
        moved = backgrounds_that { |background| moved_by_tiled_camera?(background) }
        moved.each do |name, background|
          background.scroll_x ||= IR::Nodes::Background.scroll_vars(name).first
          background.scroll_y ||= IR::Nodes::Background.scroll_vars(name).last
        end
        add_camera_to_scrolls_in_place(moved)
        cameras.each { |node| keep_camera(node, moved) }
        across, down = @sprite_camera
        # A drawn Array's sprites are declared before the game starts, apart from the tree.
        trees = [@program, *@boot_inits]
        trees.flat_map { |tree| tree.walk.select { |node| moved_by_tiled_camera_object?(node) } }.each do |object|
          object.x = Build.binop(:-, object.x, Build.var_ref(across))
          object.y = Build.binop(:-, object.y, Build.var_ref(down))
        end
        switch_camera_with_screens if @camera_on_both
      end

      # Put where +node+, a `camera` statement, is: the camera kept in its two variables, and,
      # in a game with another kind of screen too, the statement itself for that screen, reading
      # them so that what it names is worked out once, and the camera kept for the sprites while
      # the tiled screen is up, where they keep it apart.
      def keep_camera(node, moved)
        across, down = @tiled_camera
        kept = [Build.set(across, node.x), Build.set(down, node.y)]
        if @camera_on_both
          node.x = Build.var_ref(across)
          node.y = Build.var_ref(down)
          on_other = Build.if_(Build.binop(:==, Build.var_ref(CAMERA_ON_TILES), Build.int(0)))
          sprites = set_sprite_camera(*camera_read)
          on_other.else = Build.else_(*sprites) unless sprites.empty?
          kept << on_other
        end
        replace_statement_with(node, *kept, *scrolls_written_in_place(moved))
        return unless on_other

        on_other.add_child(node)
        node.parent = on_other
      end

      # A painted or turning screen shows the camera by moving its window over the picture, and
      # the window stays where it was left as the screen changes. A tiled screen shows the same
      # camera through its scrolls and sprites, so the window goes back to the corner as that
      # screen comes up, and to the camera again as another kind does.
      #
      # A scene makes the change as its first statement, once its screen is up: a console putting
      # up a screen of another kind can put the window back at the corner. A tiled scene's change
      # is made before the dispatch that picks it too, and so is that of a scene that loads first,
      # which does not run on the pass it takes the screen.
      def switch_camera_with_screens
        at_boot(Build.set(CAMERA_ON_TILES, Build.int(@default_screen_mode == :tiled ? 1 : 0)))
        ensure_var(CAMERA_ON_TILES)
        scenes = @scene_screens.keys
        switch_camera_before_dispatches(scenes.select { |name| @scene_screens[name] == :tiled || @scene_loads_first[name] })
        switch_camera_in_scenes(scenes.reject { |name| @scene_screens[name] == :tiled })
      end

      def switch_camera_before_dispatches(early)
        @program.walk.select { |node| node.kind == :case }.each do |dispatch|
          picked = dispatch.clauses.select { |_value, target| early.include?(target) }
          changes = picked.group_by { |_value, target| @scene_screens[target] }.map do |mode, clauses|
            while_scene_up([dispatch.var, clauses.map(&:first)], camera_for_screen(mode))
          end
          replace_statement_with(dispatch, *changes, dispatch) unless changes.empty?
        end
      end

      def switch_camera_in_scenes(names)
        @program.children.select { |node| node.kind == :func && names.include?(node.name) }.each do |scene|
          change = camera_for_screen(@scene_screens[scene.name])
          scene.children.unshift(change)
          change.parent = scene
        end
      end

      # What a screen of +mode+ coming up does to the camera's window, only on the change.
      def camera_for_screen(mode)
        tiles = mode == :tiled
        nought = [Build.int(0), Build.int(0)]
        window, sprites = tiles ? [nought, camera_read] : [camera_read, nought]
        Build.if_(Build.binop(:==, Build.var_ref(CAMERA_ON_TILES), Build.int(tiles ? 0 : 1)),
                  Build.camera(x: window[0], y: window[1]),
                  *set_sprite_camera(*sprites),
                  Build.set(CAMERA_ON_TILES, Build.int(tiles ? 1 : 0)))
      end

      # The camera's two numbers, read from where it is kept.
      def camera_read = @tiled_camera.map { |var| Build.var_ref(var) }

      # The statements that keep how far sprites are placed back, none where that is the camera.
      def set_sprite_camera(across, down)
        return [] if @sprite_camera == @tiled_camera

        @sprite_camera.zip([across, down]).map { |var, number| Build.set(var, number) }
      end

      # A game with no game loop has no gap between frames to write the scrolls in, so it keeps
      # each scroll where the game wrote it (Builder#write_between_frames). Those scrolls take the
      # camera too, and the camera writes the scroll of every background it moves where it is
      # moved. A game with a loop changes nothing here: its scrolls are written in the gap.
      def scrolls_written_in_place(moved)
        return [] unless @frame_boundaries.empty?

        moved.map { |name, background| scroll_write_node(name, background) }
      end

      def add_camera_to_scrolls_in_place(moved)
        return unless @frame_boundaries.empty?

        across, down = @tiled_camera
        @inline_scroll_nodes.each do |node|
          next unless moved.key?(node.name)

          node.x = Build.binop(:+, node.x, Build.var_ref(across))
          node.y = Build.binop(:+, node.y, Build.var_ref(down))
        end
      end

      # Whether the game shows a tiled screen: it asks for `screen :tiled`. A game that names no
      # screen paints, and on a `screen :rotozoom` the camera keeps its own meaning.
      def tiled_screen?
        @program.walk.any? { |node| node.kind == :screen && node.mode == :tiled }
      end

      # Whether the game shows a turning screen, by a `screen` line or a scene's own screen.
      def turning_screen?
        lines = @program.walk.select { |node| node.kind == :screen }.map(&:mode)
        (lines + @scene_screens.values).include?(:rotozoom)
      end

      # Whether the game shows tiled screens alone: its `screen` lines, and the screen each scene
      # that paints draws on. A scene with no line of its own that paints nothing shows no screen.
      def every_screen_tiled?
        lines = []
        routines = {} # by name, found once for every scene
        @program.walk do |node|
          case node.kind
          when :screen then lines << node.mode
          when :func then routines[node.name] = node
          end
        end
        painting = @scene_screens.select { |name, _mode| scene_paints?(name, routines) }
        (lines + painting.values).uniq == [:tiled]
      end

      # The statements that paint on a painted screen.
      PAINTING_STATEMENTS = %i[
        clear_screen fill_rect draw_rect_at pixel draw_text draw_digit blit blit_pose draw_column_at
        draw_place fill_face background save_region restore_region
      ].freeze # :nodoc:

      # Whether the scene called +name+ paints, by a line of its own or of a routine it calls.
      # +routines+ is the program's routines by name.
      def scene_paints?(name, routines)
        scene = routines[name] or return false

        called = IR::Reach.routines_called_among(routines, [scene]).map { |routine| routines.fetch(routine) }
        IR::Reach.statements_from(scene, *called).any? { |node| PAINTING_STATEMENTS.include?(node.kind) }
      end

      # Put +fresh+ statements where +node+ is, in its parent's statements, each one's parent
      # that statement's. +node+ is a statement, never an operand.
      def replace_statement_with(node, *fresh)
        container = node.parent
        at = container.children.index { |child| child.equal?(node) }
        container.children[at, 1] = fresh
        fresh.each { |statement| statement.parent = container }
      end

      # Whether the tiled camera moves +background+ (a DeclaredBackground): every one but a
      # status bar and a turning background. A background painted into a picture takes no scroll
      # of its own, and the window over the picture moves it.
      def moved_by_tiled_camera?(background)
        !background.node.bar? && !background.node.affine && !background.turns_each_frame?
      end

      # Whether the tiled camera moves +node+, a sprite: every one but a letter or digit of
      # `draw_text`/`draw_number`, which is the score and the lives at a fixed place on the
      # screen and stays still as a status bar does, a sprite declared `fixed: true`, and one over
      # a painted picture.
      def moved_by_tiled_camera_object?(node)
        node.kind == :object && !node.over_picture && !@hud_objects.include?(node.name) &&
          !@camera_fixed_objects.include?(node.name)
      end

      # The scroll write of background +name+ (a DeclaredBackground's), gated to its scenes: the
      # game's own scroll, plus the tiled camera where the game moves one and it moves this
      # background. Fresh nodes each call, so no node is in two places in the tree.
      def scroll_write_node(name, background)
        across, down = @tiled_camera if @tiled_camera && moved_by_tiled_camera?(background)
        scroll = Build.scroll_background(name, x: scroll_plus_camera(background.scroll_x, across),
                                               y: scroll_plus_camera(background.scroll_y, down))
        while_any_scene_up(background.scene_gates, scroll)
      end

      def scroll_plus_camera(scroll_var, camera_var)
        scroll = Build.var_ref(scroll_var)
        camera_var ? Build.binop(:+, scroll, Build.var_ref(camera_var)) : scroll
      end

      public

      # The colors a fade can go to. Black and white are what the display can blend
      # the whole screen toward without redrawing anything.
      FADE_COLORS = %i[black white].freeze  # :nodoc:
      LEFT_OUT = :left_out                    # :nodoc: An argument the game did not write

      # Fades the whole screen toward black or white.
      #
      # `amount` is how far, from 0 (the picture as drawn) to 100 (nothing left but that colour).
      # Nothing is redrawn. The picture is all still there and comes back untouched when the fade
      # lifts, so this costs the same however much is on screen, and it works on either kind of
      # screen.
      #
      # ```ruby
      # fade :black             # black out
      # fade :black, 0          # back to normal
      # fade :white, 50         # halfway to white
      # ```
      #
      # It sets the level at the moment you call it. To fade over time, move a variable and pass
      # it. This is what `fade_in` and `fade_out` are built on.
      #
      # ```ruby
      # level = 0
      # game_loop do
      #   level += (100 - level).clamp(-4, 4)   # walk it up over a few frames
      #   fade :black, level
      # end
      # ```
      #
      # `under:` puts the fade at a place in the stack instead of over the whole picture. It names
      # a layer, and that layer and everything in front of it are left alone. Fade the game out and
      # keep the score showing:
      #
      # ```ruby
      # layers :world, :actors, :ui
      # fade :black, 100, under: :ui
      # ```
      #
      # `inside:` holds the fade to a rectangle of the screen and leaves the rest as drawn.
      # `outside:` fades everything but the rectangle. Fade the view and keep the status bar under
      # it, or dim a game behind a pause box:
      #
      # ```ruby
      # fade :black, 100, inside: [0, 0, 240, 128]
      # fade :black, 50, outside: [60, 40, 120, 80]
      # ```
      #
      # ### Each channel by the same number of steps
      #
      # A colour is made of red, green and blue, each a number from 0 to 31. A percentage moves
      # every channel by a share of the way it has to go. `by:` and `back_by:` move every channel
      # by the same number of its 31 and stop it at the end. So toward white the bright channels
      # arrive first, and toward black the dim ones do. That is how many console games fade.
      #
      # ```ruby
      # fade :white, by: n        # each channel has gone n of its 31 toward white
      # fade :white, back_by: n   # each channel has come n of its 31 back from white
      # ```
      #
      # `by: 0` and `back_by: 31` are the picture as drawn. `by: 31` and `back_by: 0` are all
      # white, or all black with `:black`. Go out with `by:` and come back with `back_by:`: at the
      # same distance from white, the two are different pictures.
      #
      # The number is a whole number from 0 to 31, or a variable or a calculation that is one. A
      # number the game works out is held to 0..31. The fade covers every colour on the screen,
      # also one that Sprite#draw_with or `recolor` puts on while the fade is on. Every console
      # makes it. The one screen that cannot is the Advance's plain `screen :bitmap`, which keeps a
      # colour in every pixel, so there write `screen :bitmap, tear_free: true`.
      #
      # In one pass, the last `fade` or `tint` written is the one in force, of any kind. A running
      # `fade_out`, `fade_in` or `flash_screen` writes its own fade once a frame, before your
      # lines. So a `fade` line that runs on every pass wins over it, and a line that runs once is
      # replaced on the next frame. These verbs and `fade_level` count in percentages and do not
      # read `by:`. To bring the screen back from `by:`, use `back_by:` or `by: 0`. A `fade_in`
      # after `by: 31` shows the whole picture at once, as it does after `fade :white, 100`.
      #
      # * `toward` - `:black` or `:white`.
      # * `amount` - how far, from 0 to 100: a number, a variable or a calculation. A fraction asks
      #   for finer steps. Left out, it is 100, all the way.
      # * `by:` - how many of a channel's 31 steps to move toward the colour. Give it in place of
      #   `amount`.
      # * `back_by:` - how many of the 31 steps to come back from the colour. Give it in place of
      #   `amount`.
      # * `under:` - a layer this fade sits under. The default is the whole screen.
      # * `inside:` - the rectangle `[x, y, width, height]` the fade is held to.
      # * `outside:` - the rectangle the fade leaves alone.
      #--
      # The display does a rectangle with a window, a rectangle it is told about, and its darkening
      # switched on in one part and off in the other, so it is as free as a whole-screen fade.
      #++
      # :call-seq:
      #   fade(toward, amount = 100, under: nil, inside: nil, outside: nil)
      #   fade(toward, by:)
      #   fade(toward, back_by:)
      def fade(toward, amount = LEFT_OUT, under: nil, inside: nil, outside: nil,
               by: LEFT_OUT, back_by: LEFT_OUT)
        unless FADE_COLORS.include?(toward)
          raise ArgumentError,
                "fade goes to :black or :white. You gave #{toward.inspect}."
        end
        unless LEFT_OUT.equal?(by) && LEFT_OUT.equal?(back_by)
          refuse_channel_fade_beside!(amount, by: by, back_by: back_by,
                                              under: under, inside: inside, outside: outside)
          direction, number = LEFT_OUT.equal?(by) ? [:back_by, back_by] : [:by, by]
          return record_channel_fade(toward, direction, number)
        end

        amount = 100 if LEFT_OUT.equal?(amount)
        node, bits = effect_amount(:fade, amount)
        reaches, area = fade_area(under, inside, outside)
        check_effect_layer!(:fade, under) if under

        record(Build.fade(toward: toward, amount: node, under: under, fraction_bits: bits, reaches: reaches,
                          area: area))
        ensure_var(amount)
      end

      private

      # `fade` told `by:` or `back_by:` (+direction+), which counts a channel's steps rather than a
      # percentage.
      def record_channel_fade(toward, direction, number)
        refuse_channel_fade_number!(direction, number)

        amount = DSL::Value.node_for(number)
        record(Build.fade(toward: toward, amount: amount, channel_direction: direction))
        ensure_var(number)
      end

      def refuse_channel_fade_beside!(amount, by:, back_by:, under:, inside:, outside:)
        word = LEFT_OUT.equal?(by) ? :back_by : :by
        unless LEFT_OUT.equal?(by) || LEFT_OUT.equal?(back_by)
          raise ArgumentError, "fade takes `by:` or `back_by:`, not both. `by:` goes toward the colour and " \
                               "`back_by:` comes back from it. To fix this, give one of them."
        end
        unless LEFT_OUT.equal?(amount)
          raise ArgumentError, "fade takes a percentage or `#{word}:`, not both. To fix this, give one of them."
        end
        place = (:under unless under.nil?) || (:inside unless inside.nil?) ||
                (:outside unless outside.nil?)
        return unless place

        raise ArgumentError, "fade takes `#{word}:` for the whole screen only, and this line has `#{place}:`. " \
                             "To fix this, remove `#{place}:`, or give `fade` a percentage."
      end

      def refuse_channel_fade_number!(word, number)
        if number.nil?
          raise ArgumentError, "fade `#{word}:` got nil, which is no number. To fix this, " \
                               "give a whole number from 0 to 31, or remove `#{word}:`."
        end
        if number.is_a?(Float) || DSL::Fraction.bits_of(number)
          raise ArgumentError, "fade `#{word}:` takes a whole number from 0 to 31, and this one is a fraction. " \
                               "To fix this, give a whole number."
        end
        written = DSL::Value.fixed_number(number)
        return if written.nil? || (0..Graphics::Color::CHANNEL_STEPS).cover?(written)

        raise ArgumentError, "fade `#{word}:` is a number of a channel's steps, from 0 to 31. You gave #{written}."
      end

      # Which side of a rectangle a fade reaches, and the rectangle as the display's window
      # takes it: [left, top, right, bottom], the right and bottom one past the last column and
      # row, clipped to the screen. A rectangle wholly off the screen, or of no width or
      # height, holds nothing. Nil and nil for a fade over the whole screen.
      def fade_area(under, inside, outside)
        return [nil, nil] if inside.nil? && outside.nil?

        refuse_fade_area_beside!(under, inside, outside)
        reaches, rect = inside ? [:inside, inside] : [:outside, outside]
        refuse_fade_area_shape!(reaches, rect)
        x, y, w, h = rect
        width, height = read_screen_size(:fade)
        left, right = [x, x + w].map { |edge| edge.clamp(0, width) }
        top, bottom = [y, y + h].map { |edge| edge.clamp(0, height) }
        empty = left >= right || top >= bottom
        [reaches, empty ? [0, 0, 0, 0] : [left, top, right, bottom]]
      end

      def refuse_fade_area_beside!(under, inside, outside)
        if inside && outside
          raise ArgumentError, "fade takes `inside:` or `outside:`, not both. Give the one rectangle the fade " \
                               "is held to (`inside:`) or the one it leaves alone (`outside:`)."
        end
        return unless under

        raise ArgumentError, "fade takes `under:` or a rectangle, not both. `under:` places the fade in the " \
                             "stack, and `inside:` or `outside:` holds it to part of the screen. To fix this, " \
                             "give one of them."
      end

      def refuse_fade_area_shape!(word, rect)
        return if rect.is_a?(Array) && rect.size == 4 && rect.all?(Integer)

        raise ArgumentError, "fade `#{word}:` takes a rectangle as four whole numbers you write: " \
                             "[x, y, width, height], in pixels. You gave #{Messages::PlainWords.words_for_given(rect)}."
      end

      public

      # Tints the whole screen toward a colour, such as red for damage, blue for cold water or
      # orange for a sunset.
      #
      # It is `fade`'s sibling, for the colours a fade cannot reach. `amount` is how far, from 0
      # (the picture as drawn) to 100 (nothing left but that colour). Nothing is redrawn, so the
      # picture is all still there and comes back untouched when the tint lifts.
      #
      # ```ruby
      # tint :red               # everything red
      # tint :red, 0            # back to normal
      # tint :orange, 30        # a warm wash over the picture
      # ```
      #
      # Like `fade`, it sets the level where you call it, so tinting over time is a variable moved
      # a little each frame:
      #
      # ```ruby
      # hurt = 0
      # game_loop do
      #   hurt += (0 - hurt).clamp(-6, 6)   # ease it back off
      #   tint :red, hurt
      # end
      # ```
      #
      # * `color` - the colour to move the picture toward.
      # * `amount` - how far, from 0 to 100: a number, a variable or a calculation. A fraction asks
      #   for finer steps.
      def tint(color, amount = 100)
        node, bits = effect_amount(:tint, amount)
        record(Build.tint(color: Graphics::Color.resolve(color), amount: node, fraction_bits: bits))
        ensure_var(amount)
      end

      # Shows the whole screen in flat blocks, as the pixelate effect of a scene change, a hit, a
      # dream or a teleport.
      #
      # `size` is how many pixels a block is each way: 1 is the picture as drawn, 8 is blocks of
      # eight by eight, and 16 is the biggest the console draws. Nothing is redrawn. The console
      # does it as it draws, so the picture is all still there and comes back untouched, and it
      # costs the same however much is on screen.
      #
      # ```ruby
      # pixelate 8              # big blocks
      # pixelate 1              # back to normal
      # ```
      #
      # It sets the size where you call it, so pixelating over time is a variable moved a little
      # each frame:
      #
      # ```ruby
      # blocks = 1
      # game_loop do
      #   blocks += (16 - blocks).clamp(-1, 1)
      #   pixelate blocks
      # end
      # ```
      #
      # `under:` leaves part of the picture as drawn. It names a layer, and that layer and
      # everything in front of it stay sharp. Pixelate the game and keep the score readable:
      #
      # ```ruby
      # layers :world, :actors, :ui
      # pixelate 8, under: :ui
      # ```
      #
      # A game names one place, and every `pixelate` in it names the same one.
      #
      # * `size` - how many pixels a block is each way, from 1 to 16: a number, a variable or a
      #   calculation.
      # * `under:` - a layer left as drawn with everything in front of it. The default is the whole
      #   screen.
      # * `sprites:` - `false` puts the backgrounds alone in blocks and leaves every sprite as
      #   drawn, which is all a Super Nintendo's display can do, so a game for one says it:
      #   `pixelate 16 - brightness, sprites: false`. It is one choice for the whole game, like the
      #   place.
      # * `status_bar:` - `true` puts a status bar in blocks too, in the one grid from the top of the
      #   screen that everything else's blocks are in. Otherwise a status bar stays as drawn. It is
      #   one choice for the whole game too.
      def pixelate(size, under: nil, sprites: true, status_bar: false)
        DSL::Condition.refuse_as_option!(:pixelate, :sprites, sprites)
        DSL::Condition.refuse_as_option!(:pixelate, :status_bar, status_bar)
        size = DSL::Value.whole(size)
        refuse_unusable_block_size!(size)
        check_effect_layer!(:pixelate, under) if under
        refuse_second_pixelate_place!(under)
        refuse_second_pixelate_sprites!(sprites)
        refuse_second_pixelate_bar!(status_bar)

        record(Build.pixelate(size: DSL::Value.node_for(size), under: under, keeps_sprites: !sprites,
                              bar_in_blocks: status_bar))
        ensure_var(size)
      end

      # Makes a light: the picture as drawn inside a circle, and darkened everywhere outside it.
      #
      # It is a lantern in a cave, a torch in a dungeon or a searchlight sweeping a yard. Declare
      # it once, where it starts, and move it with the handle it gives back. To close the light over
      # the whole screen, use the ready-made `iris_out`.
      #
      # ```ruby picture=loop frames=120
      # VBlank.game "LANTERN", consoles: %i[gba] do
      #   screen :tiled, backdrop: rgb(3, 4, 7)
      #   image :stone, "#" => rgb(14, 13, 15),
      #                 "." => rgb(7, 6, 8) do
      #     <<~ART
      #       #######.
      #       #######.
      #       #######.
      #       ........
      #       ###.####
      #       ###.####
      #       ###.####
      #       ........
      #     ART
      #   end
      #   image :gem, "#" => :cyan, "o" => :white,
      #               "." => :transparent do
      #     <<~ART
      #       ...##...
      #       ..#oo#..
      #       .#oo###.
      #       #oo#####
      #       ########
      #       .######.
      #       ..####..
      #       ...##...
      #     ART
      #   end
      #   # a cave wall, with gems about it
      #   tiles :wall, "#" => :stone
      #   background :cave, tiles: :wall,
      #              map: ("#" * 30 + "\n") * 20
      #   [[30, 72], [90, 96], [140, 66],
      #    [200, 84]].each_with_index do |place, n|
      #     sprite :"gem#{n}", image: :gem,
      #                        at: place
      #   end
      #   light = spotlight at: [30, 80],
      #                     radius: 30, dark: 80
      #   across = 30
      #   frame = 0
      #   game_loop do
      #     # over to the right and back again
      #     across += frame < 60 ? 3 : -3
      #     light.move_to across, 80
      #     # and it flickers bigger and smaller
      #     light.radius += frame % 40 < 20 ? 1 : -1
      #     frame = (frame + 1) % 120
      #   end
      # end
      # ```
      #
      # ```ruby
      # light = spotlight at: [120, 80], radius: 40, dark: 75
      # game_loop do
      #   light.move_to hero.x + 8, hero.y + 8
      # end
      # ```
      #
      # `at:`, `radius:` and `dark:` are where the light starts, applied once at power-on, as a
      # variable's start is. The game moves the light with Spotlight#move_to and changes
      # Spotlight#radius and Spotlight#dark. Nothing is redrawn. The console darkens the picture as
      # it draws it, so a light costs the same however much is on screen.
      #
      # `spotlight` with nothing after it gives back the game's light, which is how anything that
      # works on the light finds it, such as an `iris_out` or a routine in another file. A game with
      # no light yet gets one that reaches past every edge of the screen and darkens nothing, so the
      # picture is as drawn until something moves it.
      #
      # `outside: :nothing` makes a light that shows nothing outside it, where a light otherwise
      # darkens what is there. Outside the circle no layer and no sprite is drawn, so the screen's
      # backdrop colour shows, black unless the game gave the screen another. It is the circle a
      # scene change closes, and the one light that shares a scene with a see-through layer, because
      # it darkens nothing and the layer goes on mixing inside the circle. Its `dark` is then a
      # switch, 0 for off and 100 for on, which is what `iris_out` and `iris_in` set. It is said once,
      # where the game's light is declared.
      #
      # ```ruby
      # spotlight outside: :nothing    # the game's light, off until an iris_out closes it
      # spotlight at: [120, 80], radius: 40, outside: :nothing
      # ```
      #
      # * `at:` - where the middle of the light starts, as `[x, y]` in screen pixels.
      # * `radius:` - how far it reaches from its middle, in pixels.
      # * `dark:` - how dark the picture is outside it, from 0 (as drawn) to 100 (black).
      # * `outside:` - `:darkened` (what a light does unless told) or `:nothing`.
      #--
      # The console is told where the circle is one row at a time, so the circle's edge is worked
      # out for each row, in the gap before every frame. Returns a DSL::Spotlight.
      #++
      def spotlight(at: nil, radius: nil, dark: nil, outside: nil)
        refuse_verb_in_scene_setup!(:spotlight, :frames)
        refuse_unknown_light_outside!(outside)
        note_verb_site(:spotlight)
        said = !(at.nil? && radius.nil? && dark.nil?)
        shuts_out = outside == :nothing
        if @spotlight && !said
          refuse_light_outside_changed!(shuts_out) unless outside.nil?
          return @spotlight
        end

        refuse_second_spotlight!
        refuse_spotlight_off_tiles!
        at ||= read_screen_size(:spotlight).map { |side| side / 2 }
        refuse_spotlight_with_no_radius! if said && radius.nil?
        radius ||= Spotlights::LARGEST
        dark ||= said ? Spotlights::DARK_UNSAID : 0
        refuse_spotlight_start!(at, radius, dark)

        column, row, reach, darkness = [*at, radius, dark].map { |given| DSL::Value.whole(given) }
        light = DSL::Spotlight.new(x: var(Spotlights::X, column), y: var(Spotlights::Y, row),
                                   radius: var(Spotlights::RADIUS, reach), dark: var(Spotlights::DARK, darkness),
                                   builder: self)
        @spotlight_tables = Spotlights.declare_tables(self)
        shade = Spotlights.shade_node(self, light, shuts_out: shuts_out)
        push_container(shade) { Spotlights.work_out_half_width(self, light, @spotlight_tables) }
        record(shade)
        @spotlight_shade = shade
        @spotlight_unsaid = !said && outside.nil?
        @spotlight = light
      end

      # The hook behind Spotlight#shape: the block's statements become the ones the light runs
      # once a row, and what it gives back the row's two edges, held to the screen. The circle
      # the light had is put aside.
      # Hook behind `shape` on the light, documented on `spotlight`.
      def record_light_shape(light, &block)  # :nodoc:
        refuse_light_shape_with_no_block!(block)
        refuse_second_light_shape!
        shade = @spotlight_shade
        before = @variables.to_a
        shade.children.clear
        edges = nil
        begin
          @shaping_light = true
          push_container(shade) { edges = yield(DSL::Value.handed_to_block(self, Build.var_ref(Spotlights::ROW))) }
        ensure
          @shaping_light = false
        end
        left, right = light_edges(light, edges)
        shade.left = DSL::Value.node_for(DSL::Value.whole(left))
        shade.right = DSL::Value.node_for(DSL::Value.whole(right))
        # The count of frames is the framework's, even where the shape is the first to read it.
        own = @variables.to_a - before - IR::Reach::FRAME_VARIABLES
        refuse_light_shape_with_side_effects!(shade, own)
        start_own_variables_every_row(shade, own)
        @light_shape_own = own
        @light_shaped = true
      end

      # The hook behind Spotlight#circle: the statements that work out the light's circle on
      # +row+, into a variable of the shape's own, which is handed back.
      # Hook behind `circle` on the light, documented on `spotlight`.
      def light_circle(light, row)  # :nodoc:
        unless @shaping_light
          raise ArgumentError, "`light.circle` works out a row of the light's circle for a shape. " \
                               "To use it, call it inside `light.shape { |row| ... }`."
        end

        @light_circles = (@light_circles || 0) + 1
        Spotlights.work_out_half_width(self, light, @spotlight_tables, row: row, into: :"__spotlight_circle_#{@light_circles}")
      end

      # The hook behind Spotlight#show_now: the light worked out again here, for the picture
      # being drawn.
      # Hook behind `show_now` on the light, documented on `spotlight`.
      def show_light_now  # :nodoc:
        record(Build.show_light_now)
      end

      # Refusal for a game written when the fast fill was a verb of its own: `fill_rect` picks the
      # console's fast fill itself now.
      def dma_fill_rect(*)  # :nodoc:
        raise ArgumentError,
              "`dma_fill_rect` is not a verb now. To fix this, write `fill_rect` with the same numbers " \
              "and colour. `fill_rect` uses the fast fill of the console for you."
      end

      # Draws one column of a picture, stretched to a height the game works out.
      #
      # A first-person view is made of this. For each strip across the screen a game works out how
      # far away the wall is, turns that into a height, and draws a column of a wall picture that
      # tall: near walls tall and far walls short. Do that across the screen and a flat grid of
      # cells looks like rooms you can walk through.
      #
      # ```ruby
      # draw_column_at :bricks, slice: ray_hit, x: col * 2, top: top, height: tall
      # ```
      #
      # A height of zero or less draws nothing, and anything off the top or bottom of the screen is
      # clipped, so a wall you are nose to nose with needs no test around it. All of `slice:`, `x:`,
      # `top:` and `height:` can be worked out as the game runs.
      #
      # * `name` - a picture made with `image`.
      # * `slice:` - which column of the picture, which part of the wall you are looking at.
      # * `x:` - where it lands on the screen.
      # * `top:` - the screen row it starts on.
      # * `height:` - how tall to stretch it.
      # * `width:` - how many pixels across the strip is, set while the game is built. The default
      #   is 1. A view that draws strips wider than a pixel wants this and not a loop of its own,
      #   since the whole strip shows the same picture column at the same height, and one walk down
      #   the screen fills all of it.
      def draw_column_at(name, slice:, x:, top:, height:, width: 1)
        unless @images.key?(name)
          raise ArgumentError,
                "draw_column_at needs a picture. There is no image :#{name}. " \
                "Define it with `image :#{name} do ... end` first."
        end
        unless width.is_a?(Integer) && width.positive?
          raise ArgumentError,
                "draw_column_at needs a `width:` of 1 or more, settled while you build. " \
                "Got #{Messages::PlainWords.words_for_given(width)}. A strip's width is a property of the view, not " \
                "something the game works out as it runs."
        end

        slice, x, top, height = [slice, x, top, height].map { |operand| DSL::Value.whole(operand) }
        record(Build.draw_column_at(name, DSL::Value.node_for(slice), DSL::Value.node_for(x),
                                    DSL::Value.node_for(top), DSL::Value.node_for(height), width: width))
        [slice, x, top, height].each { |operand| ensure_var(operand) }
      end

      # Draws a filled rectangle at a place and to a height that the game works out as it runs.
      #
      # The place and the height can each be a variable, a calculation or a plain number. Only the
      # width is set while the game is built, and it must be even for the fast fill. A height the
      # game works out is what a bar or a column needs, such as a health meter that shrinks, a wall
      # column in a first-person view or a tower that grows. A height of zero or less draws
      # nothing, so a bar can empty completely without a test around it.
      #
      # ```ruby
      # draw_rect_at 8, 8, 40, health, :red     # a meter as tall as the health left
      # ```
      #
      # * `x_pos` and `y_pos` - the top left corner.
      # * `w` - the width in pixels. It must be even.
      # * `h` - the height in pixels.
      # * `c` - the fill colour.
      def draw_rect_at(x_pos, y_pos, w, h, c)
        refuse_unknown_color!(c)
        record_runtime_rect(x_pos, y_pos, w, h, c)
      end

      # Lays out a board of equal cells and gives a handle for painting them one at a time.
      #
      # The game then works in cell coordinates (0, 1, 2 and so on) and the handle does the pixel
      # arithmetic, so a tile game reads as a tile game and each step touches only the cells that
      # changed.
      #
      # A snake and its food on a board of 8 columns and 5 rows. Grid#set_cell takes a column and a
      # row, not pixels:
      #
      # ```ruby picture=still
      # screen :bitmap
      # board = grid :board, cols: 8, rows: 5, cell: 30,
      #                      over: :black
      # # A dim checkerboard, so each cell can be counted.
      # dim = rgb8(48, 48, 48)
      # repeat(40) do |at|
      #   col = at % 8
      #   row = at / 8
      #   if (col + row) % 2 == 1
      #     board.set_cell col, row, dim
      #   end
      # end
      # # The snake: its head, then its body.
      # board.set_cell 5, 2, :white
      # board.set_cell 4, 2, :green
      # board.set_cell 3, 2, :green
      # board.set_cell 3, 3, :green
      # # The food.
      # board.set_cell 6, 1, :red
      # game_loop {}
      # ```
      #
      # In a game that moves, paint only the cells that changed:
      #
      # ```ruby
      # board = grid :board, cols: 30, rows: 20, cell: 8, over: :black
      # board.set_cell   x, y, :white   # paint one cell
      # board.clear_cell x, y           # return it to the background (:black)
      # ```
      #
      # * `name` - the board's name, as a symbol.
      # * `cols:` - how many columns across.
      # * `rows:` - how many rows down.
      # * `cell:` - a cell's size in pixels. It must be even.
      # * `over:` - the background colour a cleared cell shows.
      #
      # Returns a handle that answers Grid#set_cell and Grid#clear_cell.
      def grid(name, cols:, rows:, cell:, over:)
        DSL::Grid.new(self, name: name, cols: cols, rows: rows, cell: cell, over: over)
      end

      private

      # Record the node the block builds from the rectangle's four numbers when each was
      # written in the program (a bare number, or a handle standing for one), or a
      # `draw_rect_at` when the game works any of them out as it runs. That one remembers
      # +verb+, the verb the author wrote, so a message about the line names it.
      def record_fixed_or_runtime_rect(verb, x, y, w, h, c)
        x, y, w, h = [x, y, w, h].map { |operand| DSL::Value.whole(operand) }
        fixed = [x, y, w, h].map { |operand| DSL::Value.fixed_number(operand) }
        return record_runtime_rect(x, y, w, h, c, written_as: verb) if fixed.include?(nil)

        record(yield(*fixed))
      end

      # Record a rectangle whose four numbers are read as the program runs. +written_as+ is the
      # verb the author wrote, where it was not `draw_rect_at`.
      def record_runtime_rect(x, y, w, h, c, written_as: nil)
        x, y, w, h = [x, y, w, h].map { |operand| DSL::Value.whole(operand) }
        record(Build.draw_rect_at(DSL::Value.node_for(x), DSL::Value.node_for(y),
                                  DSL::Value.node_for(w), DSL::Value.node_for(h), c, written_as: written_as))
        ensure_var(x)
        ensure_var(y)
        ensure_var(w)
        ensure_var(h)
      end

      # A block is a whole number of pixels, and the console has sizes from one pixel, which
      # is the picture as drawn, to sixteen. A size written in the program outside those is
      # a slip worth saying; one the game works out is held to them as it runs.
      def refuse_unusable_block_size!(size)
        largest = IR::Backends::Blocks.largest_for(@program.pixel_size || 1)
        fixed = DSL::Value.fixed_number(size)
        return if fixed.nil? || (1..largest).cover?(fixed)

        raise ArgumentError,
              "pixelate's size is how many pixels a block is each way, from 1 to #{largest}. " \
              "You gave #{fixed}. A size of 1 is the picture as drawn."
      end

      # Which things are drawn in blocks is settled as the cartridge is built. The console
      # keeps that as a switch on each background and each sprite, and the switches are
      # set once: all that changes while the game runs is the size of a block. So a game
      # has one answer to "what is left as drawn", and two different ones is a friendly
      # error here rather than a second set of switches to keep in step every frame.
      def refuse_second_pixelate_place!(under)
        @pixelate_place = under unless defined?(@pixelate_place)
        return if @pixelate_place == under

        said = ->(place) { place ? "`under: :#{place}`" : "no `under:`" }
        raise ArgumentError,
              "This game already pixelates with #{said.call(@pixelate_place)}, and now with " \
              "#{said.call(under)}. A game pixelates from one place in the stack, because which " \
              "things are drawn in blocks is settled once, before it runs. To fix this, give " \
              "every `pixelate` the same `under:`."
      end

      # ...and so is whether the sprites are among them: one choice for the whole game.
      def refuse_second_pixelate_sprites!(sprites)
        unless [true, false].include?(sprites)
          raise ArgumentError, "The `sprites:` setting of `pixelate` must be true or false. You gave #{sprites.inspect}."
        end

        @pixelate_sprites = sprites unless defined?(@pixelate_sprites)
        return if @pixelate_sprites == sprites

        raise ArgumentError,
              "This game pixelates with `sprites: false` in one place and with the sprites in blocks " \
              "in another. The build sets which things are in blocks one time, before the game runs. " \
              "To fix this, give every `pixelate` the same `sprites:`."
      end

      # ...and whether a status bar is among them: one choice for the whole game.
      def refuse_second_pixelate_bar!(status_bar)
        unless [true, false].include?(status_bar)
          raise ArgumentError,
                "The `status_bar:` setting of `pixelate` must be true or false. You gave #{status_bar.inspect}."
        end

        @pixelate_bar = status_bar unless defined?(@pixelate_bar)
        return if @pixelate_bar == status_bar

        raise ArgumentError,
              "This game pixelates with `status_bar: true` in one place and with the status bar as drawn " \
              "in another. The build sets which things are in blocks one time, before the game runs. " \
              "To fix this, give every `pixelate` the same `status_bar:`."
      end

      # Switch the light off in the scenes it is off in: those that see through a layer, or
      # fade under one (see IR::LightScenes). Each scene sets, as it starts its pass, whether
      # the light is on, and the light's darkness is that much of what the game sets — so
      # every backend works out the same picture from the program alone. A game whose light
      # is on in every scene gets none of this.
      def finalize_light_switch
        return unless @spotlight

        refuse_light_shape_variable_shared!
        dark = IR::LightScenes.dark(program)
        return if dark.empty?

        var(IR::LightScenes::ON, 1)
        scenes = IR::LightScenes.scenes(program)
        program.walk.select { |node| node.kind == :func && scenes.include?(node.name) }.each do |scene|
          switch = Build.set(IR::LightScenes::ON, Build.int(dark.key?(scene.name) ? 0 : 1))
          scene.children.unshift(switch)
          switch.parent = scene
        end
        light = IR::LightScenes.light_of(program)
        light.amount = Build.binop(:*, light.amount, Build.var_ref(IR::LightScenes::ON))
      end

      def refuse_light_shape_with_no_block!(block)
        return if block

        raise ArgumentError, "`light.shape` needs a block that gives back each row of the light: " \
                             "`light.shape { |row| 40 - (row - light.y).abs }`."
      end

      def refuse_second_light_shape!
        return unless @light_shaped

        raise ArgumentError, "This game gives the light a shape twice. A light has one shape. " \
                             "To fix this, keep one `light.shape`, and work the difference out inside it."
      end

      # A row's two edges, held to the screen, from what a shape gave back: a half width either
      # side of the light's middle (never less than nothing), or [left, right] as they are.
      def light_edges(light, edges)
        screen = read_screen_size(:spotlight)[0]
        number = ->(edge) { edge.is_a?(Integer) || edge.is_a?(DSL::Value) }
        if edges.is_a?(Array) && edges.length == 2 && edges.all?(&number)
          left, right = edges
        elsif number.call(edges)
          half = edges.clamp(0, screen)
          left = light.x - half
          right = light.x + half
        else
          refuse_light_edges!(edges)
        end
        [left.clamp(0, screen), right.clamp(0, screen)]
      end

      def refuse_light_edges!(edges)
        raise ArgumentError, "`light.shape` needs a block that gives back a half width (a number) " \
                             "or a row's two edges, [left, right]. This one gave back #{edges.inspect}."
      end

      # What a shape may do, and why it is a short list: the rows are worked out in the gap before
      # a frame, and the console skips them on a frame where nothing they read has changed. So a
      # row has to come out of the row and the game's numbers alone. A shape works numbers out —
      # from variables, tables and arithmetic — keeps them in variables of its own, branches and
      # loops; anything else would read something the console does not watch, or change the game
      # at different times on different machines.
      LIGHT_SHAPE_STATEMENTS = %i[set add sub copy negate abs negate_abs clamp if else repeat table].freeze  # :nodoc:
      LIGHT_SHAPE_VALUES = %i[int var_ref binop neg bit_not absolute clamped mul_fix div_fix shift_right
                              table_get data_byte].freeze  # :nodoc:

      # What the commonest things a shape cannot do are, said as the game writes them.
      LIGHT_SHAPE_CANNOT = { list_get: "read a list", list_len: "read a list", held: "read the buttons",  # :nodoc:
                             pressed: "read the buttons", players_connected: "read the buttons", chance: "pick a number at random",
                             call: "call a routine", call_one_of: "call a routine" }.freeze

      # Refused where the shape is written, so the error points at it: anything off the list above,
      # a random number, which moves the stream every other part of the game draws from, and a
      # change to any variable the shape did not declare.
      def refuse_light_shape_with_side_effects!(shade, own)
        [*shade.children, shade.left, shade.right].flat_map { |part| part.walk.to_a }.each do |node|
          # A repeat also writes its own counter, which is no variable of the game's.
          written = node.own_variables_written.first if node.category == :var
          if written == Randomness::RNG_STATE
            raise ArgumentError, "The light's shape picks a number at random. The random numbers are one stream " \
                                 "that the whole game shares, and a shape cannot move it. To fix this, pick " \
                                 "the number outside the shape into a variable, and read that variable in the shape."
          end
          unless (node.value? ? LIGHT_SHAPE_VALUES : LIGHT_SHAPE_STATEMENTS).include?(node.kind)
            did = LIGHT_SHAPE_CANNOT.fetch(node.kind) { "use `#{Messages::PlainWords.verb_written(node)}`" }
            raise ArgumentError, "The light's shape tries to #{did}. A shape can only work numbers out from " \
                                 "the game's numbers and tables, keep them in variables it declares, branch and " \
                                 "repeat. To fix this, do the work outside the shape, keep the number in a " \
                                 "variable, and read that variable in the shape."
          end
          next if written.nil? || own.include?(written)

          raise ArgumentError,
                "The light's shape changes the variable :#{written}. A shape can change only the variables it " \
                "declares itself. To fix this, declare a variable inside the shape's block, or change " \
                ":#{written} outside the shape."
        end
      end

      # A shape's own variables start every row as they were declared. Nothing then carries from
      # one row to the next, or from one frame to the next, so a row is the row and the game's
      # numbers and nothing else — which is what lets the console keep rows it worked out before.
      def start_own_variables_every_row(shade, own)
        own.reverse_each do |name|
          start = @boot_inits.find { |node| node.kind == :set && node.var == name }&.value
          reset = Build.set(name, start ? start.copy : Build.int(0))
          note_not_a_second_write(reset) if single_write?(name)
          shade.children.unshift(reset)
          reset.parent = shade
        end
      end

      # The variables a shape declared are its alone: one the rest of the game also reads or
      # changes would be put back every row, so the game would see it change for no reason, and
      # on the console only on the frames whose rows are worked out again.
      def refuse_light_shape_variable_shared!
        return unless @light_shape_own&.any?

        in_shade = @spotlight_shade.walk.to_set
        program.walk.reject { |node| in_shade.include?(node) }.each do |node|
          shared = (node.own_variables_named & @light_shape_own).first
          next unless shared

          raise ArgumentError,
                "The light's shape declares the variable :#{shared}, and the rest of the game uses it too. " \
                "A shape puts its own variables back on every row. To fix this, give the shape's variable " \
                "a name of its own."
        end
      end

      # A game has one light. The console has one window shaped row by row, and a light is
      # that window, so a second `spotlight` would quietly take the first one's place.
      def refuse_second_spotlight!
        return unless @spotlight

        if @spotlight_unsaid
          raise ArgumentError,
                "This game declares `spotlight` after an `iris_out` (or a `spotlight` with nothing " \
                "after it) already gave it a light. A game has one light. To fix this, declare " \
                "`spotlight at: [x, y], radius: r` before the first `iris_out`."
        end

        raise ArgumentError,
              "This game declares `spotlight` twice. A game has one light, and moves it with the " \
              "handle the first `spotlight` gives back. To fix this, keep the handle " \
              "(`light = spotlight at: [x, y], radius: r`) and change `light.x`, `light.y`, " \
              "`light.radius` and `light.dark` where the second light was."
      end

      LIGHT_OUTSIDES = %i[darkened nothing].freeze  # :nodoc:

      def refuse_unknown_light_outside!(outside)
        return if outside.nil? || LIGHT_OUTSIDES.include?(outside)

        raise ArgumentError,
              "`spotlight outside:` is what the picture is outside the light: `outside: :darkened` " \
              "(what a light does unless told) or `outside: :nothing` (nothing is drawn there). " \
              "You gave #{outside.inspect}."
      end

      # What is outside the light is settled as the cartridge is built, since it decides what
      # the display is told at power-on and which scenes the light can share. So it is set where
      # the game's one light is declared, and asking for the light again with the other answer
      # is refused rather than quietly ignored.
      def refuse_light_outside_changed!(shuts_out)
        return if @spotlight_shade.shuts_out == shuts_out

        wanted = shuts_out ? ":nothing" : ":darkened"
        if @spotlight_unsaid
          raise ArgumentError,
                "This game asks for `spotlight outside: #{wanted}` after an `iris_out` (or a `spotlight` " \
                "with nothing after it) already gave it a light. A game has one light. To fix this, " \
                "write `spotlight outside: #{wanted}` before the first `iris_out`."
        end

        raise ArgumentError,
              "This game asks for `spotlight outside: #{wanted}`, and its light was declared with the " \
              "other answer. A game has one light, and what is outside it is set once. To fix this, " \
              "give `outside: #{wanted}` to the `spotlight` that declares the light, and to no other."
      end

      # A light is a window in the picture the console composes from tiles. A bitmap screen
      # is one picture the game paints, with nothing composed to cut a window in; the
      # turning-background screen has the window, but this framework does not switch it on
      # there yet, and the console would darken the whole screen.
      def refuse_spotlight_off_tiles!
        return if @screen_mode.nil? || @screen_mode == :tiled

        raise ArgumentError,
              "`spotlight` needs a `screen :tiled`. This game is on `screen :#{@screen_mode}`, where " \
              "a light would darken the whole screen and not only the part outside it. To fix this, " \
              "use `screen :tiled` for the screen with the light."
      end

      def refuse_spotlight_with_no_radius!
        raise ArgumentError,
              "`spotlight` needs `radius:`, how far the light reaches in pixels: " \
              "`spotlight at: [120, 80], radius: 40`. To get the game's light back, write `spotlight` " \
              "with nothing after it."
      end

      # Where a light starts is a number, applied once at power-on like a variable's; where
      # it goes after that is the handle's.
      def refuse_spotlight_start!(at, radius, dark)
        unless at.is_a?(Array) && at.length == 2 && at.all?(Integer)
          raise ArgumentError,
                "`spotlight at:` is where the light starts, as two whole numbers: `at: [120, 80]`. " \
                "You gave #{Messages::PlainWords.words_for_given(at)}. To move it as the game runs, use the handle: `light.move_to x, y`."
        end
        unless radius.is_a?(Integer) && radius >= 0
          raise ArgumentError,
                "`spotlight radius:` is how far the light reaches, as a whole number of pixels, 0 or " \
                "more. You gave #{Messages::PlainWords.words_for_given(radius)}. To change it as the game runs, use `light.radius`."
        end
        return if dark.is_a?(Integer) && (0..100).cover?(dark)

        raise ArgumentError,
              "`spotlight dark:` is how dark the picture is outside the light, as a whole number from " \
              "0 to 100. You gave #{Messages::PlainWords.words_for_given(dark)}. To change it as the game runs, use `light.dark`."
      end

      # A fade's or a tint's amount for the tree, and how many bits of fraction it carries
      # (nil for a whole percentage). An amount with a fraction — a Float, or a value that
      # holds one — is a percentage all the same, kept finer, and a long fade walked by it
      # moves a step on every frame rather than every other (see IR::Fading).
      def effect_amount(verb, amount)
        bits = DSL::Fraction.bits_of(amount)
        written = amount.is_a?(Float)
        node = written ? Build.int(DSL::Fraction.scale(amount, bits)) : DSL::Value.node_for(amount)
        fixed = written ? amount : DSL::Value.fixed_number(amount)
        fixed = fixed.fdiv(1 << bits) if fixed && bits && !written
        if fixed && !(0..100).cover?(fixed)
          raise ArgumentError,
                "#{verb}'s amount is how far to go, from 0 to 100. You gave #{fixed}."
        end

        [node, bits]
      end

      # The colors a screen was told to show, resolved the same way every draw verb
      # resolves one, so a name, a hex string and a raw value all mean the same thing
      # here as they do there.
      def resolve_screen_colors(colors, tear_free)
        return nil if colors.nil?

        unless colors.is_a?(Array) && !colors.empty?
          raise ArgumentError, "screen colors: needs a list of colors, like [:black, :red, ...]. Got #{colors.inspect}."
        end

        unless tear_free
          raise ArgumentError,
                "screen colors: works only with `screen :bitmap, tear_free: true`. A plain bitmap " \
                "screen holds a full color in every pixel, so it has no table to fill in."
        end

        if colors.length > IR::Palette::CAPACITY
          raise ArgumentError,
                "screen colors: got #{colors.length} colors, and the screen shows at most " \
                "#{IR::Palette::CAPACITY}. Give a shorter list."
        end

        colors.map { |spec| Graphics::Color.resolve(spec) }
      end

      def validate_coords!(x, y)
        # Only a place written in the game is known while it is built; one the game works out
        # is drawn (and clipped) as the game plays.
        return unless x.is_a?(Integer) || y.is_a?(Integer)

        width, height = read_screen_size(:pixel)
        if x.is_a?(Integer) && !(0...width).cover?(x)
          raise ArgumentError, "x=#{x} is outside the screen. Use an x from 0 to #{width - 1}."
        end
        return unless y.is_a?(Integer) && !(0...height).cover?(y)

        raise ArgumentError, "y=#{y} is outside the screen. Use a y from 0 to #{height - 1}."
      end
    end
  end
end
