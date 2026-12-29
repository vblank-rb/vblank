# frozen_string_literal: true

module VBlank
  class Builder
    #--
    # Tiles whose pixels the game paints as it runs: `tiles :box, from: list, count: n`.
    #
    # Every other tile is a picture fixed while the cartridge is built, uploaded once and
    # merged with any tile that came out the same. These are the opposite on every count. The
    # pixels live in a list the game owns and writes as it likes, so nothing about them is
    # known while the game is built — a name, a score, a message typed a letter at a time, a
    # meter, a map drawn from where the player has been. They are never merged, because two of
    # them that look the same now may not on the next frame. And they reach the screen only
    # when the game calls `changed`, which copies the whole list in the gap between frames.
    #
    # The list holds the pixels the way the console's video memory does, so the copy is a
    # plain copy and a game can match another cartridge's buffer byte for byte: one byte is two
    # pixels, the left one in the low four bits, and each four bits is a place in the run's
    # colour list, place 0 see-through. A tile is eight rows of four bytes.
    #
    # That form is the Advance's, and every other console converts it as it copies, which is
    # work for each tile on each `changed`. A game that repaints many tiles a frame on one of
    # those sets `console_format: true` and writes the bytes the console keeps instead
    # (Console::Description#tile_planes), which are copied with nothing converted. It changes
    # nothing on the Advance, whose copy is plain already. It is off unless asked for, because
    # such a list means something different on each console.
    #++
    module TileRuns
      # Bytes one tile of a run takes in its list: 8 rows of 8 pixels, two pixels a byte.
      TILE_BYTES = 32  # :nodoc:

      # A plain Array of bytes given to `from:`: the statement of its run, which names the list the
      # Array is kept in once every line of the game has been read (#finalize_array_pixel_lists),
      # and what that check asks of the Array again then: +needed+ bytes for +what+, a run that
      # `tiles` or `image` declared +at+ a line of the game.
      ArrayPixels = Data.define(:node, :array, :name, :what, :count, :own_form, :at)  # :nodoc:

      # The game marks the list as moved (see DSL::TileRun#changed). Where the program is paced by
      # frames the copy waits for the gap after this frame — see #finalize_tile_copies — and
      # the flag set here is what tells it to; where it is not, the copy stays where it was
      # asked for, since there is no gap to move it to.
      # Hook behind `changed` on tiles painted from a list, documented on `tiles`.
      def request_tile_copy(name)  # :nodoc:
        return if copied_as_scene_comes_up?(name)

        mask = tile_run_pending(name)
        record(Build.set(mask, Build.binop(:|, Build.var_ref(mask), Build.int(tile_run_bit(name)))))
        @inline_tile_copies << record(Build.copy_tiles(name))
      end

      # `changed now: true`: the copy stays where the game asked for it, paced or not, and the
      # run is not owed another in the gap — the list is in video memory already.
      # Hook behind `changed now: true` on tiles painted from a list, documented on `tiles`.
      def emit_tile_copy_in_place(name)  # :nodoc:
        return if copied_as_scene_comes_up?(name)

        record(Build.copy_tiles(name))
      end

      private

      def keep_array_pixels(node, array, name, what:, count:, own_form:)
        return unless array

        (@array_pixels ||= []) << ArrayPixels.new(node: node, array: array, name: name, what: what, count: count,
                                                 own_form: own_form, at: Messages::AuthorSource.at_author_line)
      end

      # The compiler keeps an Array the game changes as a list of its own, which it makes where the
      # walk of the game's lines first changes the Array, after this run was declared. So the run
      # is pointed at that list once the walk is over. An Array no line changes has no such list,
      # and one is made here holding what setup left in the Array. (The compiler refuses to put an
      # Array with a `width:` where another Array can be, so the list found is the only one.)
      def finalize_array_pixel_lists
        (@array_pixels || []).each do |pixels|
          # Setup can change the Array after the run is declared, and it is the Array as setup
          # leaves it that the game starts with.
          refuse_unfit_pixel_items!(pixels.name, pixels.array, pixels.count, what: pixels.what, own_form: pixels.own_form, at: pixels.at)
          room = @ruby_compiler_places&.room_held(pixels.array)
          pixels.node.list = room ? room.list_names.first : fixed_pixel_list(pixels)
        end
      end

      def fixed_pixel_list(pixels)
        list, start = %w[list start].map { |part| Messages::MadeNames.make(:tile_run_pixels, run: pixels.name, part: part) }
        count = pixels.array.size
        at_boot(Build.list_new(list, count, width: :byte, full_of: 0))
        at_boot(Build.table(start, pixels.array.map { |byte| byte & 0xFF }, width: :byte, signed: false))
        at_boot(Build.list_copy(list, table: start, at: Build.int(0), count: count))
        list
      end

      # Refuses a plain Array given as pixels that does not hold +count+ tiles of bytes.
      def refuse_unfit_pixel_array!(name, array, count, what: "tiles", own_form: false)
        refuse_unfit_pixel_items!(name, array, count, what: what, own_form: own_form)
        return unless RubyCompiler.compiling?(self) && compiled_array_settings(array).width != :byte

        raise ArgumentError, "#{what} :#{name} gets its pixels from an Array, which must hold bytes. " \
                             "To fix this, #{make_pixel_array_words(pixel_array_bytes(count, own_form))}."
      end

      # Refuses a plain Array of pixels whose items are not bytes, or which holds too few of them.
      # +at+ names the line of the game, where the game is no longer on it.
      def refuse_unfit_pixel_items!(name, array, count, what:, own_form:, at: "")
        needed = pixel_array_bytes(count, own_form)
        unless array.all? { |byte| byte.is_a?(Integer) && byte.between?(-128, 255) }
          raise ArgumentError, "#{what} :#{name} gets its pixels from an Array, which must hold whole numbers from " \
                               "-128 to 255, two pixels in each. To fix this, #{make_pixel_array_words(needed)}.#{at}"
        end
        return if array.size >= needed

        raise ArgumentError, "#{what} :#{name} has #{count} #{count == 1 ? 'tile' : 'tiles'}, and each tile is #{pixel_tile_bytes(own_form)} bytes, so its " \
                             "Array needs #{needed} items. It has #{array.size}. To fix this, #{make_pixel_array_words(needed)}.#{at}"
      end

      def pixel_tile_bytes(own_form) = own_form && console.tile_planes ? console.tile_planes * 8 : TILE_BYTES

      def pixel_array_bytes(count, own_form) = count * pixel_tile_bytes(own_form)

      def make_pixel_array_words(needed) = "make it with `Array.new(#{needed}, 0, width: :byte)`"

      # Which runs are owed a copy, as bits of a few variables rather than a flag apiece: a bit
      # per run, thirty to a variable so a mask never reaches the sign bit. That is what lets
      # the gap between frames ask one question of all of them (see #finalize_tile_copies).
      RUNS_PER_MASK = IR::Nodes::CopyOwedTiles::RUNS_PER_MASK  # :nodoc:

      def tile_run_pending(name) = Messages::MadeNames.make(:tile_run_pending, number: @tile_runs.index(name) / RUNS_PER_MASK)
      def tile_run_bit(name) = 1 << (@tile_runs.index(name) % RUNS_PER_MASK)

      # The run's place among the runs is settled as it is declared, which is where its mask
      # starts at nought — once for each mask, however many runs share it.
      # A run declared again — the same name in a second scene — keeps the place it has.
      def register_tile_run(name, what:)
        refuse_tile_run_name_shared!(name, what)
        tile_runs_in_scene_setups << name if @scene_setup
        return if @tile_runs.include?(name)

        @tile_runs << name
        mask = tile_run_pending(name)
        return unless (@tile_runs.index(name) % RUNS_PER_MASK).zero?

        at_boot(Build.set(mask, Build.int(0)))
        ensure_var(mask)
      end

      # A run is copied by its name, so painted tiles and a painted image of one name would take
      # each other's place, and neither would show.
      def refuse_tile_run_name_shared!(name, what)
        first = (@tile_run_kinds ||= {})[name] ||= what
        return if first == what

        raise ArgumentError, "The game has both tiles :#{name} and image :#{name}, and it paints both. It copies " \
                             "what it paints by name, so each needs a name of its own. To fix this, give the image " \
                             "another name, such as `:#{name}_picture`."
      end

      # A run the `initialize` of a scene class declares is copied as its scene comes up, as the list holds it then, and before that the
      # place it goes to in video memory is another scene's. So a copy asked for as the game is set up is left out.
      def copied_as_scene_comes_up?(name) = !@scene_setup.nil? && tile_runs_in_scene_setups.include?(name)

      def tile_runs_in_scene_setups = @tile_runs_in_scene_setups ||= Set.new

      def tile_run_masks = @tile_runs.map { |name| tile_run_pending(name) }.uniq

      # `tiles` given a list rather than a picture file. The run's tiles are keyed 1 to
      # +count+ in the order their bytes sit in the list, and any other keys are ordinary
      # tiles drawn beside them — a box's frame round the run, say.
      #
      # With +first_color_solid+, for the runs of a background that keeps each list's first colour
      # (Nodes::TileRun#first_color_solid), the run holds its list with that colour in place 0. The
      # game's own `tiles` never asks for it.
      def define_tile_run(name, tile_map, first_color_solid: false)
        tile_map = tile_map.dup
        list = tile_map.delete(:from)
        count = tile_map.delete(:count)
        given = tile_map.delete(:colors)
        own_form = tile_map.delete(:console_format) == true
        held_in = tile_map.delete(:held_in)
        side = tile_map.delete(:tile_side) || 8
        if tile_map.key?(:black)
          raise ArgumentError,
                "tiles :#{name}: black: has no use here. These tiles are painted as places in colors:, so place 0 " \
                "is see-through and black at any other place is already solid. Remove black:."
        end
        colors = first_color_solid ? colors_as_declared(given) : tile_run_colors(name, given)
        colors_name = given if given.is_a?(Symbol)
        refuse_tile_run_on_bitmap_screen!(name)
        refuse_bad_tile_run_count!(name, count, list)
        array = list if list.is_a?(Array)
        if array
          refuse_unfit_pixel_array!(name, array, count * ((side / 8)**2), own_form: own_form)
        else
          refuse_tile_run_list_unfit!(name, list, count * ((side / 8)**2), own_form: own_form)
        end
        refuse_tile_run_key_taken!(name, tile_map, count)

        images = (1..count).map { |number| Messages::MadeNames.make(:tile_run_tile, run: name, number: number) }
        images.each do |image|
          @images[image] = [side, side]
          @painted_colors[image] = colors
          @painted_colors_names[image] = colors_name
        end
        node = record(Build.tile_run(name, list: array ? name : list.name, tiles: images, colors: colors,
                                           colors_name: colors_name, console_format: own_form, held_in: held_in,
                                           tile_side: side))
        node.first_color_solid = true if first_color_solid
        keep_array_pixels(node, array, name, what: "tiles", count: count * ((side / 8)**2), own_form: own_form)
        register_tile_run(name, what: "tiles")

        tiles(name, images.each_with_index.to_h { |image, i| [i + 1, image] }.merge(tile_map))
        DSL::TileRun.new(self, name)
      end

      # A painted picture's size. On a console that draws a sprite whole, at one of a few sizes
      # (Console::Description#sprite_sizes), it is one of those rather than cut into pieces the way
      # a bigger drawn picture is, because the game writes its bytes in the order one sprite keeps
      # its tiles. On a console whose build cuts every sprite's picture into 8×8 pieces, it is any
      # size in whole pieces.
      def refuse_picture_run_size!(name, width, height)
        sizes = console.sprite_sizes
        unless sizes
          return if [width, height].all? { |side| side.is_a?(Integer) && side.positive? && (side % 8).zero? }

          raise ArgumentError, "The game paints image :#{name}, so it is drawn in whole 8x8 pieces. " \
                               "It is #{width.inspect}x#{height.inspect}. To fix this, make each side a multiple of 8."
        end
        return if sizes.include?([width, height])

        raise ArgumentError, "The game paints image :#{name}, so it must be a size the console " \
                             "draws a sprite at. It is #{width.inspect}x#{height.inspect}. The sizes are " \
                             "#{sizes.map { |w, h| "#{w}x#{h}" }.join(', ')}."
      end

      # `image` given a list rather than art: a picture a sprite shows, painted by the game. Its
      # tiles are the list's 32-byte runs left to right and then top to bottom, which is the
      # order a sprite's tiles are kept in.
      def define_picture_run(name, opts)
        refuse_unknown_picture_options!(name, :painted, opts)
        list = opts[:from]
        width = opts[:width]
        height = opts[:height]
        colors = tile_run_colors(name, opts[:colors], what: "image")
        colors_name = opts[:colors] if opts[:colors].is_a?(Symbol)
        refuse_tile_run_on_bitmap_screen!(name, what: "image")
        refuse_picture_run_size!(name, width, height)
        own_form = opts[:console_format] == true
        array = list if list.is_a?(Array)
        if array
          refuse_unfit_pixel_array!(name, array, (width / 8) * (height / 8), what: "image", own_form: own_form)
        else
          refuse_tile_run_list_unfit!(name, list, (width / 8) * (height / 8), what: "image", own_form: own_form)
        end

        @images[name] = [width, height]
        @painted_colors[name] = colors
        @painted_colors_names[name] = colors_name
        node = record(Build.tile_run(name, list: array ? name : list.name, tiles: [], colors: colors, picture: name,
                                           width: width, height: height, colors_name: colors_name,
                                           console_format: own_form))
        keep_array_pixels(node, array, name, what: "image", count: (width / 8) * (height / 8), own_form: own_form)
        register_tile_run(name, what: "image")
        DSL::TileRun.new(self, name)
      end

      # Copy each run whose list moved, in the gap between frames, and only on a frame where
      # the game asked for it. Calling `changed` sets a flag; the gap copies and clears it. That is
      # what makes three `changed` in one frame one copy, and what keeps the copy out of the
      # middle of a frame, where the top of the screen would show the old pixels and the
      # bottom the new.
      #
      # The game loop asks one question, however many runs there are: is any bit of any mask
      # set? Only then does it call the routine that copies — the one place the code for each
      # run lives. The game loop is run on every frame of every scene, so a check and a copy
      # written into it for each run were paid by every scene, the one the player plays in
      # included; and the routine runs only on a frame something was painted, so it is kept
      # in the cartridge rather than the quick memory.
      def finalize_tile_copies
        return if @tile_runs.empty? || @frame_boundaries.empty?

        @inline_tile_copies.each { |node| node.parent&.children&.delete(node) }
        declare_painted_copies_routine
        @frame_boundaries.each do |wait_node|
          container = wait_node.parent
          at = container&.children&.index(wait_node)
          next unless at

          any = tile_run_masks.map { |mask| Build.var_ref(mask) }.reduce { |a, b| Build.binop(:|, a, b) }
          node = Build.if_(Build.binop(:!=, any, Build.int(0)), Build.call(PAINTED_COPIES))
          container.children.insert(at + 1, node)
          node.parent = container
        end
      end

      # The routine the game loop calls on a frame with a run owed a copy.
      PAINTED_COPIES = Messages::MadeNames.make(:painted_copies)  # :nodoc:

      # Built here, once every run is known, rather than handed to `func`: the routines a game
      # wrote are built already. Listed with them so a call to it counts as one to a routine.
      def declare_painted_copies_routine
        @functions[PAINTED_COPIES] = proc {}
        push_container(Build.func(PAINTED_COPIES, fast: false)) do
          # One step for every run, so the routine walks a table of them rather than holding a
          # test and a copy for each one.
          record(Build.copy_owed_tiles(@tile_runs.dup, tile_run_masks))
          tile_run_masks.each { |mask| record(Build.set(mask, Build.int(0))) }
        end
      end

      # A list a run paints from must not be shifted. Dropping the front item moves where the
      # first item lives — the list becomes a ring that wraps round its own memory — so its
      # bytes are no longer in the order the tiles read them. Refused here, once every routine
      # is built, so that a `shift` anywhere in the game is seen and both backends refuse it
      # alike rather than the interpreter drawing the shifted order and the console stopping.
      #
      # An Array a run paints from must keep every item too: a byte taken from it is read by the
      # console as it was left in memory, and by the interpreter as none
      # (#refuse_shrunk_pixel_arrays!).
      def refuse_shifted_tile_run_lists!
        return if @tile_runs.empty?

        runs = @program.walk.select { |node| node.kind == :tile_run }
        refuse_shrunk_pixel_arrays!(runs)
        shifted = @program.walk.filter_map { |node| node.name if node.kind == :list_drop && node.from == :front }
        run = runs.find { |node| shifted.include?(node.list) } or return
        what = run.picture ? "image" : "tiles"
        raise ArgumentError, "#{what} :#{run.name} gets its pixels from list :#{run.list}, and the game also uses " \
                             "`shift` on it. A shift moves the first item, so the bytes are no longer in the order " \
                             "that #{what} :#{run.name} reads them. To fix this, do not use `shift` on list :#{run.list}."
      end

      # An Array the game changes is kept as a list of its own, so what takes items out of it is a
      # list_drop of that list, or the list emptied.
      def refuse_shrunk_pixel_arrays!(runs)
        arrays = (@array_pixels || []).to_h { |pixels| [pixels.node.list, pixels] }
        return if arrays.empty?

        taken = @program.walk.find do |node|
          (node.kind == :list_drop || (node.kind == :list_new && node.empties)) && arrays.key?(node.name)
        end or return
        pixels = arrays.fetch(taken.name)
        raise ArgumentError, "#{pixels.what} :#{pixels.name} gets its pixels from an Array, and the game also takes " \
                             "items out of that Array, with `shift`, `pop`, `delete_at`, `clear` or a verb like them. " \
                             "#{pixels.what} :#{pixels.name} reads each byte by its place, so the Array must keep all " \
                             "of its items. To fix this, change the items with `pixels[i] = value` or with `fill`.#{pixels.at}"
      end

      # The run's colours, place 0 first: a list declared with `colors`, by name, or the
      # colours themselves.
      #
      # A list given by name is held as every picture given it by name holds it (#declared_colors):
      # place 0 see-through, whatever colour the list keeps there. So one name is one list to a
      # sprite showing a painted picture beside a picture drawn from that list, and to a background
      # holding a run beside tiles of it, and `draw_with` recolours them alike. A list read from the
      # data pack as the game starts keeps a marker at place 0, which no picture of it holds.
      def tile_run_colors(name, colors, what: "tiles")
        list = colors
        if colors.is_a?(Symbol)
          list = declared_colors(colors) or
            raise ArgumentError, "#{what} :#{name} draws from colors :#{colors}, and no list has that name. " \
                                 "Declare it first with `colors :#{colors}, [:transparent, ...]`."
        end
        unless list.is_a?(Array) && list.length.between?(2, Images::PICTURE_COLORS)
          raise ArgumentError, "#{what} :#{name} needs `colors:`: a list of 2 to #{Images::PICTURE_COLORS} colors, " \
                               "the first meaning see-through. Each four bits of the bytes picks one."
        end
        # A colour read from the data pack as the game starts is the marker it is (IR::StartFile),
        # which a build for a computer puts the file's colour in place of as it starts.
        list.map do |color|
          next color if color.is_a?(Integer) # a `colors` list, already resolved

          color == :transparent ? 0 : Graphics::Color.resolve(color)
        end
      end

      def refuse_tile_run_on_bitmap_screen!(name, what: "tiles")
        return unless @screen_mode == :bitmap

        raise ArgumentError, "The game paints #{what} :#{name}, and this screen is a bitmap. A bitmap " \
                             "screen has no tiles to copy the pixels into. To draw pixels the game works out " \
                             "on it, use `pixel` or `blit`."
      end

      def refuse_bad_tile_run_count!(name, count, list)
        return if count.is_a?(Integer) && count.positive?

        raise ArgumentError, "tiles :#{name} needs `count:`, how many tiles the #{list.is_a?(Array) ? 'Array' : 'list'} holds. It must be a whole " \
                             "number, 1 or more. Got #{Messages::PlainWords.words_for_given(count)}."
      end

      def refuse_tile_run_list_unfit!(name, list, count, what: "tiles", own_form: false)
        tile_bytes = own_form && console.tile_planes ? console.tile_planes * 8 : TILE_BYTES
        # A list the `initialize` of a scene class declared is in that scene's setup until the scenes are put in the program.
        declared = [*@program.walk, *@boot_inits, *scene_setups.each_value.flat_map { |setup| setup.node.walk.to_a }]
        made = declared.find { |node| node.kind == :list_new && node.name == list.name }
        unless made&.width == :byte
          raise ArgumentError, "#{what} :#{name} gets its pixels from list :#{list.name}, which must hold bytes. " \
                               "To fix this, declare it with `width: :byte`."
        end
        needed = count * tile_bytes
        return if made.capacity >= needed

        raise ArgumentError, "#{what} :#{name} has #{count} tiles, and each tile is #{tile_bytes} bytes of its " \
                             "list, so list :#{list.name} needs a capacity of #{needed}. It has " \
                             "#{made.capacity}. To fix this, give the list a capacity of #{needed}."
      end

      def refuse_tile_run_key_taken!(name, tile_map, count)
        taken = tile_map.keys.select { |key| key.is_a?(Integer) && key.between?(1, count) }
        return if taken.empty?

        raise ArgumentError, "tiles :#{name}: keys 1 to #{count} are the tiles the list paints, and " \
                             "#{taken.map(&:inspect).join(', ')} also names a picture. To fix this, give that " \
                             "picture a key that is not 1 to #{count}."
      end
    end
  end
end
