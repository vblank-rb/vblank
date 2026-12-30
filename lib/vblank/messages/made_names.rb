# frozen_string_literal: true

module VBlank
  module Messages
    # The names the build makes up, for routines and variables nobody wrote: the routines a
    # `save_data` record is built into and the save machinery behind them, the routine each
    # font's numbers are drawn by, the routine that writes one scene's sprites. Each kind is
    # written here once — how its name is spelled from its parts, and what a report calls it —
    # and the build makes every such name here and reads every one back here.
    #
    # That is what keeps them apart. A name is spelled with the game's own part (a record's
    # name, a font's, a scene's) after a fixed start that no other kind's start begins with,
    # or, for a save record and a pool, before a double underscore no record's or pool's name
    # can hold. So a record called :jobs is a record, not the save queue, a font called
    # :buffered_tiny cannot meet the tear-free screen's routine for :tiny, and the lists of
    # pool :guard_walk are never the lists of pool :guard.
    #
    # Reading a name back is worked out from the same spelling, so a name made and a name read
    # cannot disagree about where one part ends and the next begins.
    module MadeNames
      # How one kind is spelled — a template naming its parts, "%{part}" — what shape each
      # part may take, and, for a routine a report can name, what it is called.
      Kind = Data.define(:spelling, :parts, :words) do
        def make(values)
          format(spelling, **values).to_sym
        end

        def pattern
          Regexp.new("\\A#{Regexp.escape(spelling).gsub(/%\\\{(\w+)\\\}/) do
            "(?<#{Regexp.last_match(1)}>#{parts.fetch(Regexp.last_match(1).to_sym)})"
          end}\\z")
        end
      end

      # What a report calls each of a save record's routines.
      SAVE_JOBS = { scan: "looking a copy of save_data :%s over", save: "saving save_data :%s",
                    step: "writing save_data :%s a piece at a time",
                    load: "loading save_data :%s", erase: "erasing a copy of save_data :%s",
                    copy: "copying one copy of save_data :%s over another",
                    reset: "putting save_data :%s's things back as declared",
                    autosave: "asking for a save of save_data :%s after a change" }.freeze

      # What a record can be called: letters and digits, with one underscore between words —
      # which `save_data` holds a game to. A record's own names put its name before two
      # underscores and the save machinery's start with one, so held to this shape a record's
      # name can never run into the piece after it, into another record's, or into the
      # framework's.
      RECORD_NAME = /\A[A-Za-z][A-Za-z0-9]*(?:_[A-Za-z0-9]+)*\z/

      # The same, read back — and the table of places, which is kept the way a record is and
      # named with two underscores in front so no record can be called it, and the record the
      # `save_var`s are kept in on flash, named with one.
      RECORD = "_*[A-Za-z0-9]+(?:_[A-Za-z0-9]+)*"
      PLAIN = "[A-Za-z0-9_]+"
      ANY = ".+"

      # What a pool can be called: anything that does not hold two underscores in a row or end
      # in one — which `pool` holds a game to. A pool's own names put its name before two
      # underscores, so held to this shape the first pair of them is always where the name
      # ends, whatever comes after: a part of the pool's own, or a field called anything.
      POOL = "(?:_?[^_])+"
      POOL_NAME = /\A#{POOL}\z/

      # What ends the name of the copy of a place that a turned, lit drawing draws
      # (DSL::RelitPlace): a report calls it by the place's own name.
      LIT_PLACE_END = "~lit"  # The lit copy of a place with no shading, which has the place's own points
      SPLIT_PLACE_END = "~split"  # The lit copy of a place with a shading, which has points of its own

      # The name the game gave the place that +place+ is, or is a lit copy of.
      def self.written_place(place) = place.to_s.delete_suffix(LIT_PLACE_END).delete_suffix(SPLIT_PLACE_END)

      # What a report calls each of a pool's routines.
      POOL_JOBS = { remove: "removing an instance of pool :%s",
                    release_removed: "freeing the slots of pool :%s that a walk removed",
                    append: "putting a new instance of pool :%s last in its order",
                    unlink: "taking an instance of pool :%s out of its order" }.freeze

      # The same of a pool a plain Ruby Array made: the game calls it the Array, its items things.
      ARRAY_JOBS = { remove: "removing a thing from %s",
                     release_removed: "freeing the places of %s that a walk removed",
                     append: "putting a new thing of %s last in its order",
                     unlink: "taking a thing of %s out of its order",
                     setup_fill: "putting the things setup made in %s, before the game loop" }.freeze

      # What a report calls each of the routines that draw a run of shapes drawn at a spot
      # (IR::PlaceRun), by its part's name less its number.
      RUN_JOBS = { draw: "drawing the shapes draw_place sorts, farthest first",
                   record: "noting a shape for draw_place to draw in its turn",
                   viewer: "starting a new sort where draw_place is given another viewer",
                   order: "putting the shapes draw_place sorts in order",
                   draw_thing: "drawing one of the shapes draw_place sorts",
                   keep_thing: "keeping the faces of a shape draw_place sorts",
                   send_faces: "drawing the kept faces of draw_place, farthest first" }.freeze

      PLACES_WORDS = "finding where each save_data record lives in save memory"
      DIGIT_WORDS = ->(parts) { "drawing a draw_number's digits (:#{parts[:font]})" }

      # In the order a name is read back in: a directory entry ends in "_of" and would
      # otherwise read as a record's piece, so it is tried first.
      KINDS = {
        save_directory: Kind.new(spelling: "__save_%{record}__%{kept}_of", parts: { record: RECORD, kept: ANY },
                                 words: nil),
        save_record: Kind.new(spelling: "__save_%{record}__%{piece}", parts: { record: RECORD, piece: PLAIN },
                              words: lambda do |parts|
                                return PLACES_WORDS if parts[:record].start_with?("__")

                                job = SAVE_JOBS[parts[:piece].to_sym] or return nil
                                # The one record named with one underscore is save_var's.
                                return job.sub("save_data :%s", SAVE_VAR_WORDS) if parts[:record].start_with?("_")

                                format(job, parts[:record])
                              end),
        save_table: Kind.new(spelling: "__save__table_%{column}", parts: { column: PLAIN }, words: nil),
        save_places: Kind.new(spelling: "__save__places_%{piece}", parts: { piece: PLAIN },
                              words: ->(_) { PLACES_WORDS }),
        save_jobs: Kind.new(spelling: "__save__jobs_%{piece}", parts: { piece: PLAIN },
                            words: ->(_) { "keeping the save_data saves in line" }),
        blit_routine: Kind.new(spelling: "__blit_%{form}", parts: { form: "[a-z_0-9]+" },
                               words: ->(_) { "drawing a picture with blit" }),
        text_points_routine: Kind.new(spelling: "__text_points_direct", parts: {}, words: ->(_) { "drawing a long line of big letters" }),
        buffered_text_points_routine: Kind.new(spelling: "__text_points_buffered", parts: {},
                                               words: ->(_) { "drawing a long line of big letters" }),
        digit_routine: Kind.new(spelling: "__digit_routine_direct_%{font}", parts: { font: ANY }, words: DIGIT_WORDS),
        buffered_digit_routine: Kind.new(spelling: "__digit_routine_buffered_%{font}", parts: { font: ANY },
                                         words: DIGIT_WORDS),
        scene_sprites: Kind.new(spelling: "__sprites_scene_%{scene}", parts: { scene: ANY },
                                words: ->(parts) { "moving the sprites of scene :#{parts[:scene]}" }),
        # The routines that change a sprite behind others (a `hide`, a `show`, or going with its
        # scene), and the variables they are given.
        sprites_in_turn: Kind.new(spelling: "__sprites_in_turn_%{part}", parts: { part: PLAIN },
                                  words: lambda do |parts|
                                    case parts[:part]
                                    when /\Atake_off/ then "taking sprites off while one behind them changes"
                                    when /\Aput_back/ then "putting sprites back in front of one that changed"
                                    when /\Atouch(_|\z)/ then "finding the sprites in front of one that changes"
                                    when /\Auncover_/ then "taking one sprite off the picture"
                                    when /\Acover_/ then "painting one sprite"
                                    end
                                  end),
        scene_rows_hidden_for: Kind.new(spelling: "__scene_rows_hidden_for_%{state}", parts: { state: ANY }, words: nil),
        scene_rows_hide: Kind.new(spelling: "__hide_scene_rows_%{state}", parts: { state: ANY },
                                  words: ->(_) { "hiding the sprites of a scene that went" }),
        scene_loop_work: Kind.new(spelling: "__loop_for_scene_%{scene}__%{number}", parts: { scene: ANY, number: "\\d+" },
                                  words: ->(parts) { "the game loop's own work for scene :#{parts[:scene]}" }),
        # A statement of a routine too big for the quick memory, made a routine of its own
        # (GBA::RoutinePieces), named by where it is in its routine.
        routine_piece: Kind.new(spelling: "__piece_%{place}__of_%{routine}",
                                parts: { place: "\\d+(?:_(?:then|else|loop)_\\d+)*(?:_then)?", routine: ANY },
                                words: ->(parts) { "a part of func :#{parts[:routine]} (#{parts[:place].tr('_', ' ')})" }),
        picture_groups: Kind.new(spelling: "__picture_groups_%{set}", parts: { set: ANY },
                                 words: ->(parts) { "bringing in the pictures of picture_groups :#{parts[:set]}" }),
        still_sprites: Kind.new(spelling: "__still_objects", parts: {},
                                words: ->(_) { "writing the sprites nothing moves" }),
        held_sprite_table: Kind.new(spelling: "__held_sprite_table", parts: {},
                                    words: ->(_) { "copying the sprites that show into the console's table" }),
        scene_sprite_colors: Kind.new(spelling: "__scene_sprite_colors", parts: {},
                                      words: ->(_) { "sending the sprite colors of the scene that takes over" }),
        tile_run_tile: Kind.new(spelling: "__tile_run_%{run}__%{number}", parts: { run: ANY, number: "\\d+" },
                                words: nil),
        tile_pictures_part: Kind.new(spelling: "__tile_pictures_%{group}__%{part}", parts: { group: ANY, part: PLAIN }, words: nil),
        # The list an Array of pixels that never changes is kept in, and its first bytes.
        tile_run_pixels: Kind.new(spelling: "__tile_run_pixels_%{run}__%{part}", parts: { run: ANY, part: PLAIN },
                                  words: nil),
        # A picture's tiles kept as a table, for `copy_from` on a set of sprite tiles to load from.
        sprite_tiles_source: Kind.new(spelling: "__sprite_tiles_from_%{picture}", parts: { picture: ANY }, words: nil),
        # The words a tile picked as the game runs (Nodes::SetTile#picked_by) writes into a cell, as a table.
        picked_cells: Kind.new(spelling: "__picked_cells_%{number}", parts: { number: "\\d+" }, words: nil),
        pose_rows: Kind.new(spelling: "__pose_rows_%{number}", parts: { number: "\\d+" }, words: nil),
        tile_run_pending: Kind.new(spelling: "__tile_runs_pending_%{number}", parts: { number: "\\d+" }, words: nil),
        painted_copies: Kind.new(spelling: "__painted_copies", parts: {},
                                 words: ->(_) { "copying the pictures and tiles the game painted" }),
        canvas_part: Kind.new(spelling: "__canvas_%{canvas}__%{part}", parts: { canvas: ANY, part: PLAIN },
                              words: lambda do |parts|
                                "painting a pixel of canvas :#{parts[:canvas]}" if parts[:part] == "pixel"
                              end),
        unpacking_part: Kind.new(spelling: "__unpacking__%{part}", parts: { part: PLAIN },
                                 words: ->(parts) { "unpacking the original's data (#{parts[:part]})" }),
        canvas_font: Kind.new(spelling: "__letters_%{font}__%{part}", parts: { font: ANY, part: PLAIN },
                              words: nil),
        list_text_part: Kind.new(spelling: "__list_text_%{number}__%{part}", parts: { number: "\\d+", part: PLAIN },
                                 words: ->(_) { "drawing words held in a list" }),
        list_fill_routine: Kind.new(spelling: "__list_fill_bytes", parts: {},
                                    words: ->(_) { "filling a run of a list, as a canvas clears or fills a rectangle" }),
        list_copy_routine: Kind.new(spelling: "__list_copy_bytes", parts: {},
                                    words: ->(_) { "copying a run of a table into a list" }),
        # A loop in the setting up that pushes into a list, which costs with the list's capacity
        # (see Backends::GBA#setting_up_addresses).
        setup_fill: Kind.new(spelling: "__setup_fill_%{list}", parts: { list: ANY },
                             words: lambda do |parts|
                               "filling #{MadeNames.collection_words(parts[:list])} a push at a time, before the game loop"
                             end),
        told_turn: Kind.new(spelling: "__bg_%{background}_told_%{part}", parts: { background: ANY, part: PLAIN },
                            words: nil),
        # A background of one name declared in several scenes has a routine for each scene's
        # declaration. These come before the plain ones, which would read them as a background
        # with "__in_" in its name.
        set_swap_in_scene: Kind.new(spelling: "__set_swap_%{background}__in_%{scene}", parts: { background: ANY, scene: ANY },
                                    words: lambda do |parts|
                                      "bringing background :#{parts[:background]} of the scene :#{parts[:scene]} " \
                                        "another set of tiles"
                                    end),
        held_tiles: Kind.new(spelling: "__show_held_tiles", parts: {},
                             words: ->(_) { "writing the cells changed on backgrounds with `held: true`" }),
        held_tiles_drop: Kind.new(spelling: "__drop_held_tiles", parts: {},
                                  words: ->(_) { "forgetting the cell changes waiting for a background put up again" }),
        set_swap: Kind.new(spelling: "__set_swap_%{background}", parts: { background: ANY },
                           words: ->(parts) { "bringing background :#{parts[:background]} another set of tiles" }),
        shared_rooms: Kind.new(spelling: "__shared_rooms_%{number}__%{part}", parts: { number: "\\d+", part: PLAIN },
                               words: lambda do |parts|
                                 if parts[:part] == "take"
                                   "giving a sprite a room in sprite memory for the pose it shows"
                                 else
                                   "taking back the room of a sprite that is not shown"
                                 end
                               end),
        view_along_map_in_scene: Kind.new(spelling: "__view_along_map_%{background}__in_%{scene}",
                                          parts: { background: ANY, scene: ANY },
                                          words: lambda do |parts|
                                            "bringing the view of background :#{parts[:background]} of the scene " \
                                              ":#{parts[:scene]} along its map"
                                          end),
        view_along_map: Kind.new(spelling: "__view_along_map_%{background}", parts: { background: ANY },
                                 words: ->(parts) { "bringing the view of background :#{parts[:background]} along its map" }),
        map_cell_write_in_scene: Kind.new(spelling: "__map_cell_write_%{background}__in_%{scene}",
                                          parts: { background: ANY, scene: ANY },
                                          words: lambda do |parts|
                                            "changing a cell of the map of background :#{parts[:background]} of the scene " \
                                              ":#{parts[:scene]}"
                                          end),
        map_cell_write: Kind.new(spelling: "__map_cell_write_%{background}", parts: { background: ANY },
                                 words: ->(parts) { "changing a cell of the map of background :#{parts[:background]}" }),
        number_digits: Kind.new(spelling: "__number_digits", parts: {},
                                words: ->(_) { "working out the digits of the numbers that changed" }),
        number_digits_of: Kind.new(spelling: "__number_digits_%{form}_of_%{count}",
                                   parts: { form: "spaced|spaced_zeros|bare|bare_zeros", count: "\\d+" },
                                   words: ->(_) { "working out the digits of a number that changed" }),
        number_digits_shared: Kind.new(spelling: "__number_digits_%{form}_of_%{count}__%{part}",
                                       parts: { form: "spaced|spaced_zeros|bare|bare_zeros", count: "\\d+", part: PLAIN }, words: nil),
        number_digits_part: Kind.new(spelling: "__number_digits_%{number}__%{part}",
                                     parts: { number: "\\d+", part: PLAIN }, words: nil),
        words_scene_check: Kind.new(spelling: "__words_scene_check_%{number}", parts: { number: "\\d+" },
                                    words: ->(_) { "taking down the words of a scene that was left" }),
        words_part: Kind.new(spelling: "__words_%{part}_%{number}",
                             parts: { part: "shown|held|ran|copy|place|scene_held|scene_picked|reached|gated|gated_held", number: "\\d+(?:_\\d+)?" }, words: nil),
        pool_stacking: Kind.new(spelling: "__stacking_pool_%{pool}", parts: { pool: ANY },
                                words: ->(parts) { "putting the sprites of pool :#{parts[:pool]} oldest in front" }),
        # A pool's field is a list, and so is much of what the pool keeps for itself. The two
        # start differently, so a field called `frame`, `active` or `count` is never the
        # pool's own list of that name.
        pool_field: Kind.new(spelling: "__poolfield_%{pool}__%{field}", parts: { pool: POOL, field: ANY },
                             words: nil),
        pool_part: Kind.new(spelling: "__pool_%{pool}__%{part}", parts: { pool: POOL, part: PLAIN },
                            words: lambda do |parts|
                              job = POOL_JOBS[parts[:part].to_sym]
                              job && format(job, parts[:pool])
                            end),
        # The items `start_over` copies back into a list that setup changed after declaring it.
        start_list: Kind.new(spelling: "__startlist_%{list}", parts: { list: ANY }, words: nil),
        # The numbers lists start with (IR::StartTables).
        start_table: Kind.new(spelling: "__start_numbers_%{number}", parts: { number: "\\d+" }, words: nil),
        draw_order: Kind.new(spelling: "__draw_order_%{number}__%{part}", parts: { number: "\\d+", part: PLAIN },
                             words: lambda do |parts|
                               "putting the sprites of draw_in_order ##{parts[:number]} in order" if parts[:part] == "sort"
                             end),
        # The routine one `sort!` or `sort_by!` line of a game sorts its Array by, named for the
        # Array and the line, so a profile lists each line with its cost.
        # +order+ spells the whole key, each field and its way (`y_up_x_down`, or `item_down` for
        # an Array of numbers), so two sorts on one line by different keys are two routines.
        array_sort: Kind.new(spelling: "__sort_%{array}__line_%{line}__by_%{order}",
                             parts: { array: POOL, line: "\\d+", order: "(?:_?[^_])+_(?:up|down)" },
                             words: lambda do |parts|
                               "sorting `#{parts[:array]}` at line #{parts[:line].to_i} (sort when it changes, or put a " \
                                 "new item in its place, if sorting it each frame costs too much)"
                             end),
        see_through_amounts: Kind.new(spelling: "__see_through_%{layer}", parts: { layer: ANY },
                                      words: ->(parts) { "telling the display how see-through layer :#{parts[:layer]} is" }),
        # A place's tables and lists, the variables its drawing works in, and the routine that
        # draws it (IR::PlaceDrawing).
        place_part: Kind.new(spelling: "__place_%{place}__%{part}", parts: { place: POOL, part: PLAIN },
                             words: lambda do |parts|
                               verb = case parts[:part]
                                      when "draw" then "drawing"
                                      when "light", "light_toward", "light_sides" then "lighting"
                                      end
                               "#{verb} place :#{written_place(parts[:place])}" if verb
                             end),
        # The picture of one pixel that a face of a place in one color shows.
        color_face: Kind.new(spelling: "__color_face_%{color}", parts: { color: "\\d+" }, words: nil),
        # The same for a color the light of a shape made (Place#box, #disc, #ball), darker than
        # the one the game gave.
        lit_shape_color: Kind.new(spelling: "__lit_shape_color_%{color}", parts: { color: "\\d+" }, words: nil),
        # The two for a see-through face, whose shares of itself and of what is behind it are in
        # sixteenths (IR::SeeThrough).
        mixed_color_face: Kind.new(spelling: "__mixed_face_%{color}__%{near}__%{far}",
                                   parts: { color: "\\d+", near: "\\d+", far: "\\d+" }, words: nil),
        mixed_lit_shape_color: Kind.new(spelling: "__mixed_lit_color_%{color}__%{near}__%{far}",
                                        parts: { color: "\\d+", near: "\\d+", far: "\\d+" }, words: nil),
        # An Array of face numbers the game never changes, given to `draw_place faces:`, as the
        # list it is drawn from.
        fixed_faces: Kind.new(spelling: "__fixed_faces_%{number}", parts: { number: "\\d+" }, words: nil),
        # The parts of a run of shapes drawn at a spot (IR::PlaceRun): its lists, variables and
        # the routine that draws it.
        run_part: Kind.new(spelling: "__run_%{part}", parts: { part: PLAIN },
                           words: ->(parts) { RUN_JOBS[parts[:part].sub(/_\d+\z/, "").to_sym] }),
        # The twelve variables a viewer is (DSL::Viewer).
        viewer_part: Kind.new(spelling: "__viewer_%{viewer}__%{part}", parts: { viewer: POOL, part: PLAIN }, words: nil),
        # The table of sines every viewer turned by a worked-out angle reads (IR::ViewerMotion::SINES).
        viewer_sines: Kind.new(spelling: "__viewer_sines", parts: {}, words: nil),
        # What finds an angle for every viewer told to look somewhere (IR::ViewerViews::Angles):
        # its table of arctangents, its variables and its routine.
        viewer_angles: Kind.new(spelling: "__angle_finder__%{part}", parts: { part: PLAIN }, words: nil),
        # The routine `start_over :play` calls: part :play's things back as declared.
        start_over: Kind.new(spelling: "__start_over_%{part}", parts: { part: ANY },
                             words: ->(parts) { "putting part :#{parts[:part]} back as declared, for a new game" }),
        # Not 0 while a statement of setup runs that reaches a `start_over` routine.
        setup_phase: Kind.new(spelling: "__setup_phase", parts: {}, words: nil),
        # The routine one `start_over` line of setup calls, one for each such line.
        setup_start_over: Kind.new(spelling: "__setup_start_over_%{number}_%{part}", parts: { number: "\\d+", part: ANY },
                                   words: ->(parts) { "putting part :#{parts[:part]} back, for a start_over of setup" }),
        # Where the calls of a routine that calls itself keep one of its numbers, a place for each
        # call (IR::SelfCalls).
        saved_number: Kind.new(spelling: "__saved_%{variable}", parts: { variable: ANY }, words: nil),
        # What a full room of objects does on a game built by the plain Ruby compiler
        # (RubyCompiler::FullRoom).
        object_room_search: Kind.new(spelling: "__object_room_%{part}_%{room}", parts: { part: "freed|loop", room: ANY },
                                     words: lambda do |parts|
                                       if parts[:part] == "freed"
                                         "letting go of what freed objects held, for the full #{parts[:room]}"
                                       else
                                         "looking for a loop of objects that fills the #{parts[:room]}"
                                       end
                                     end),
      }.then { |kinds| Ractor.make_shareable(kinds) }

      # Each kind's spelling as the pattern a name is read back with, worked out once: a
      # report or a guardrail reads every list and routine of a game back through these.
      PATTERNS = KINDS.transform_values(&:pattern).then { |patterns| Ractor.make_shareable(patterns) }

      # Is +name+ a routine `start_over` calls, from play or from a line of setup?
      def self.start_over_routine?(name) = %i[start_over setup_start_over].include?(read(name)&.first)

      def self.kinds = KINDS.keys

      # The name of the +kind+ made from +parts+ (see KINDS for each kind's parts).
      def self.make(kind, **parts)
        KINDS.fetch(kind).make(parts)
      end

      # Which kind +name+ is and the parts it was made from, as [kind, { part => String }], or
      # nil for a name the build did not make.
      def self.read(name)
        said = name.to_s
        PATTERNS.each do |kind, pattern|
          found = pattern.match(said) or next
          return [kind, found.named_captures.transform_keys(&:to_sym)]
        end
        nil
      end

      # What a report calls the collection a list belongs to — the thing the author declared,
      # since a list the build made up has a name the author never wrote. A pool is a list a
      # field and several of its own, and reads as its pool. A save_data record keeps lists of
      # its own too — the buffer a save is copied into first, the place each copy is in — and
      # reads as the record. A canvas keeps its pixels in one, and a draw order its order.
      # Any other list reads as itself. +arrays+ is Builder#collections_from_arrays: a list or
      # pool a plain Ruby Array made reads as that Array (#array_words).
      def self.collection_words(list_name, arrays = {})
        kind, parts = read(list_name)
        of_array = array_words(%i[pool_field pool_part].include?(kind) ? parts[:pool] : list_name, arrays)
        return of_array if of_array

        case kind
        when :pool_field, :pool_part then "pool :#{parts[:pool]}"
        when :save_record, :save_directory then save_record_words(parts[:record])
        when :save_table, :save_places, :save_jobs then SAVE_BOOKKEEPING_WORDS
        when :canvas_part then "canvas :#{parts[:canvas]}"
        when :tile_pictures_part then "tile_pictures :#{parts[:group]}"
        when :draw_order then "draw_in_order ##{parts[:number]}"
        when :place_part then "place :#{written_place(parts[:place])}"
        when :run_part then "the faces draw_place keeps to draw farthest first"
        when :start_list then "the copy start_over keeps of #{collection_words(parts[:list], arrays)}"
        when :fixed_faces then "an Array given to `draw_place` as faces:"
        when :saved_number then "the numbers that methods calling themselves keep"
        when :unpacking_part then "the data pack"
        else "list :#{list_name}"
        end
      end

      # "the Array `drops`" where a plain Ruby Array made the list or pool +name+ (+arrays+,
      # Builder#collections_from_arrays), or nil. What VBlank keeps for an Array, such as a room of
      # its objects, is given its words in full, which start "the ", and reads as them.
      def self.array_words(name, arrays)
        local = arrays[name.to_s.to_sym] or return
        local.start_with?("the ") ? local : "the Array `#{local}`"
      end

      # Whether +list_name+ is a list a run of shapes drawn at a spot is kept in (IR::PlaceRun).
      def self.run_list?(list_name) = read(list_name)&.first == :run_part

      # Is +list_name+ one a save_data record keeps for itself? Its size follows what the record
      # keeps, so what to do about a big one is keep less, not give it a smaller capacity.
      def self.save_list?(list_name)
        kind, = read(list_name)
        %i[save_record save_directory save_table save_places save_jobs].include?(kind)
      end

      # What the save machinery that belongs to no one record is called: the table of where
      # each record lives, and the line saves wait in.
      SAVE_BOOKKEEPING_WORDS = "the save_data bookkeeping"

      SAVE_VAR_WORDS = "the save_var numbers"

      # The record +record+ as the author wrote it, or as what it is for one of the framework's
      # own two, known by their exact names (IR::SaveLayout): where the save_vars are kept on
      # flash or the EEPROM, and the table of where each record lives.
      def self.save_record_words(record)
        case record.to_sym
        when IR::SaveLayout::TABLE_RECORD then SAVE_BOOKKEEPING_WORDS
        when IR::SaveLayout::SAVE_VAR_RECORD then SAVE_VAR_WORDS
        else "save_data :#{record}"
        end
      end

      # The routine a piece +name+ was cut from (GBA::RoutinePieces), or nil for any other name.
      def self.routine_cut_into(name)
        kind, parts = read(name)
        parts[:routine].to_sym if kind == :routine_piece
      end

      # What a report calls the routine +name+, or nil when it is not one the build made up (or
      # is a made-up variable, which no report names). +arrays+ is as for #collection_words.
      def self.words_for_made_name(name, arrays = {})
        kind, parts = read(name)
        return unless kind

        array_routine_words(kind, parts, arrays) || KINDS.fetch(kind).words&.call(parts)
      end

      # The words of a routine that works on a pool or a list a plain Ruby Array made, or nil for
      # any other routine.
      def self.array_routine_words(kind, parts, arrays)
        case kind
        when :pool_part
          of = array_words(parts[:pool], arrays)
          job = ARRAY_JOBS[parts[:part].to_sym]
          format(job, of) if of && job
        when :pool_stacking
          of = array_words(parts[:pool], arrays)
          "putting the sprites of #{of} oldest in front" if of
        when :setup_fill
          of = array_words(parts[:list], arrays)
          "filling #{of} a push at a time, before the game loop" if of
        end
      end
      private_class_method :array_routine_words
    end
  end
end
