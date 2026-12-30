# frozen_string_literal: true

require "did_you_mean" # DidYouMean::SpellChecker, which finds the option a mistyped name is close to

module VBlank
  class Builder
    # Pictures and colours
    #
    # `image` defines a picture, from pixel data, from an image file or from art drawn in text, and
    # `blit` draws it by name. `rgb`, `rgb8` and `color` make colours, and `colors` names a list of
    # colours that a sprite can be drawn with instead of its own. `mirror` and `upside_down` give
    # the same picture turned round without drawing it twice.
    #
    # ```ruby picture=still
    # VBlank.game "PICTURES", consoles: %i[gba] do
    #   screen :bitmap
    #   image :ship, "." => :transparent,
    #                "#" => :cyan,
    #                "o" => rgb(31, 20, 0) do
    #     <<~ART
    #       .......##.......
    #       .......##.......
    #       ......####......
    #       ......####......
    #       .....##oo##.....
    #       .....##oo##.....
    #       ....########....
    #       ..############..
    #       ################
    #       ################
    #       ##..##....##..##
    #       ##..##....##..##
    #     ART
    #   end
    #   clear_screen rgb(3, 4, 7)
    #   # one picture, drawn three times
    #   [84, 112, 140].each do |x|
    #     blit :ship, x, 74
    #   end
    #   halt
    # end
    # ```
    #
    # ```ruby
    # image :ship, "." => :transparent, "#" => :cyan do
    #   <<~ART
    #     ..#..
    #     #####
    #   ART
    # end
    # blit :ship, 100, 60
    # ```
    #--
    # A concern of Builder, mixed in so these stay flat DSL verbs.
    #++
    module Images
      # The unused 16th bit of a BGR555 color, set to mark a pixel transparent — a
      # real color is 0x0000..0x7FFF, so this can never collide with one.
      TRANSPARENT_PIXEL = 0x8000  # :nodoc:

      # A kind of picture that `image` makes: what an error calls it, the options the code that
      # makes it reads, and the words an error about an option adds after the list of them. Where
      # +note_for+ names an option, the words are added only for a mistyped name close to it.
      PictureKind = Data.define(:words, :options, :note, :note_for) do  # :nodoc:
        def initialize(words:, options:, note: "", note_for: nil) = super
      end

      # Every kind of picture, each with a list of its own, since an option of one kind can be a
      # mistake in another. SpriteTiles, PackPoses and DataPacks make some of them and check them
      # here too.
      PICTURE_KINDS = Ractor.make_shareable({  # :nodoc:
        painted: PictureKind.new(words: "a picture the game paints", options: %i[from width height colors console_format]),
        art: PictureKind.new(words: "a picture drawn in text", options: %i[colors],
                             note: ', and a color for each character, like "#" => :cyan'),
        pieces: PictureKind.new(words: "a picture given pieces:", options: %i[pieces colors size],
                                note: ". To take the pieces from a set of sprite_tiles, give tiles_from: and no colors:",
                                note_for: :tiles_from),
        shading: PictureKind.new(words: "a picture given shading:", options: %i[shading places width height]),
        places: PictureKind.new(words: "a picture given places:",
                                options: %i[places colors width height first_color_solid],
                                note: ". To light the picture with a shading, give shading: instead of colors:",
                                note_for: :shading),
        file: PictureKind.new(words: "a picture from an image file", options: %i[from width height transparent colors]),
        data: PictureKind.new(words: "a picture given data:", options: %i[data width height transparent colors]),
        tile_pose: PictureKind.new(words: "a pose of a set of sprite_tiles", options: %i[tiles_from pieces],
                                   note: ". Its pixels and colors are the set's"),
        tile_pose_of_frame: PictureKind.new(words: "a pose of a set with a frame of the data pack",
                                            options: %i[tiles_from frame first_tile origin size]),
        pack_pose: PictureKind.new(words: "a frame from the data pack",
                                   options: %i[tiles frame origin colors size bank banks]),
        pack_pixels: PictureKind.new(words: "a picture from a slot of pixels",
                                     options: %i[width height colors places see_through]),
        start_file: PictureKind.new(words: "a picture read from the pack as the game starts",
                                    options: %i[colors places width height first_color_solid],
                                    note: ". To give it other options, build the game all-in-one")
      })

      # The options that give a picture its pixels. A String that names one is a mistake that is
      # put right by the colon, in a picture of any kind.
      PIXEL_OPTIONS = %i[data from places pieces shading tiles_from frame].freeze  # :nodoc:

      # The pairs of PIXEL_OPTIONS that one picture takes. Any other two are refused.
      PIXEL_OPTION_PAIRS = Ractor.make_shareable([%i[places shading], %i[pieces tiles_from], %i[frame tiles_from]])  # :nodoc:

      # The options whose default is false, so that false is the same as leaving one out.
      OPTIONS_OFF_BY_DEFAULT = %i[transparent first_color_solid console_format].freeze  # :nodoc:

      # Defines a picture, and gives it a name for `blit`, `sprite` and the other verbs to draw
      # it by.
      #
      # A picture comes from one of three places. Give it the colour of every pixel, give it an
      # image file, or draw it in text.
      #
      # From pixel data, `data:` is rows of colours, an Array for each row, and the picture's
      # width and height are read from them. It can also be one Array of `width * height`
      # colours, row by row, with `width:` and `height:`. A colour is a name, a hex string, a raw
      # 15-bit number or `:transparent`.
      #
      # ```ruby
      # image :cross, data: [[:transparent, :red], [:red, :red]]
      # image :friend, width: 16, height: 16, data: bmp.data
      # ```
      #
      # From a file, the image is imported and embedded in one step. Add `transparent: true` for a
      # cut-out, an image with its background removed, so that the game shows through the removed
      # areas instead of a rectangle. Pixel data needs no setting: a pixel written as
      # `:transparent` is the see-through one.
      #
      # ```ruby
      # image :friend, from: "friend.png", width: 16, height: 16
      # image :friend, from: "cutout.png", width: 16, height: 16, transparent: true
      # image :things, width: 64, height: 64, data: pixels, transparent: true
      # ```
      #
      # In text, give a map from each character to a colour and a block of art. The size comes from
      # the art's shape, and one character can map to `:transparent`, so that those pixels are not
      # drawn and the background shows through.
      #
      # ```ruby
      # image :ship, "." => :transparent, "#" => :cyan, "*" => :red do
      #   <<~ART
      #     ..#..
      #     .#*#.
      #     #####
      #   ART
      # end
      # ```
      #
      # Add `colors:` for art that came from somewhere that already decided its colours, such as a
      # picture pulled out of another game or one an artist drew against a fixed set. The list is
      # that set, in its own order, see-through first. Leave it out, which is almost always right,
      # and the framework works one out from the colours in the art. The list can also be one
      # declared with `colors`, by its name, as in `colors: :sea`.
      #
      # ```ruby
      # image :link, from: "link.png", colors: [:transparent, :white, :green]
      # ```
      #
      # Art that arrived as numbers picking out of that list is given as `places:` instead of
      # pixels, which is the shape art lifted off another cartridge comes in. Place 0 means
      # see-through, unless the picture is told `first_color_solid: true`. The picture remembers
      # which place each pixel came from, so a list that holds one colour twice still tells its two
      # places apart.
      #
      # ```ruby
      # image :link, width: 16, height: 16, colors: [:transparent, :white], places: [0, 1, 1, 0]
      # ```
      #
      # A slot of the game's data pack can stand for either list: `colors: pack[:palette]`, or
      # `places: pack[:walls].tile(0)`.
      #
      # * `name` - the picture's name, as a symbol.
      # * `width:` and `height:` - the picture's size in pixels.
      # * `data:` - the colour of every pixel, in rows or in one Array.
      # * `from:` - an image file, found beside your script.
      # * `transparent:` - `true` to make the background see-through.
      # * `colors:` - the colours the picture is drawn from.
      # * `places:` - numbers picking out of that list.
      # * `first_color_solid:` - `true` for place 0 to show the list's first colour, for a
      #   picture given `places:` and a list by name that a background or a status bar draws.
      #   A sprite cannot show it. Only the Game Boy Color draws it.
      # * `shading:` - the name of a shading, for a picture a place is lit by.
      # * `pieces:`, `tiles_from:` and `frame:` - build a picture from pieces, from a set of
      #   `sprite_tiles`, or from one of an original's frames in a `data_pack`.
      # * `from:` an Array - an Array of bytes that the game paints into.
      #
      # Returns the name, so a numbered set of pictures can be an Array for `blit` and `showing:`.
      #--
      # The options are one trailing hash, not keywords, so that the character map's string keys
      # (like "#") pass through cleanly. Either way the pixels are packed to 15-bit colour and
      # embedded in the cartridge; a later `blit` draws it by name. A picture a place is lit by can
      # count into its shading's colours instead (#define_shaded_image). The list given by name is
      # what a layer drawn from several lists needs, so `draw_with` can name which of them is which
      # (see Background#draw_with). See DataPacks.
      #++
      def image(name, opts = {}, &block)
        solid = refuse_bad_image_first_color_solid!(name, opts)
        set_left_nil = opts.key?(:tiles_from) && opts[:tiles_from].nil?
        opts = options_given(opts)
        return refuse_tile_pose_without_set!(name, opts) if set_left_nil && !block && needs_tile_set?(opts)

        refuse_false_pixel_option!(name, opts)
        refuse_from_beside_data!(name, opts)
        # A picture the game paints itself, kept in a list of its own (see TileRuns).
        return define_picture_run(name, opts) if opts[:from].is_a?(DSL::List) || opts[:from].is_a?(Array)

        declare_image(name, opts, solid, &block)
        name
      end

      # +opts+ without the options that are as if left out: one given as nil, or as false where the
      # picture does without it anyway (OPTIONS_OFF_BY_DEFAULT). A String key is kept, since it is
      # a character of art drawn in text or a mistake (#refuse_unknown_picture_options!).
      private def options_given(opts)
        opts.reject do |key, value|
          key.is_a?(Symbol) && (value.nil? || (value == false && OPTIONS_OFF_BY_DEFAULT.include?(key)))
        end
      end

      # #image for every picture but one the game paints.
      private def declare_image(name, opts, solid, &block)
        # A pose drawn from tiles of a set the game loads (see SpriteTiles).
        return define_tile_pose(name, opts) if opts.key?(:tiles_from)
        # A pose that is one of the original's own frames, from the data pack (see PackPoses).
        # first_tile: is for a frame on a set of tiles, so without tiles: nothing here has pixels.
        return define_pack_pose(name, opts) if opts.key?(:frame) && (opts.key?(:tiles) || !opts.key?(:first_tile))
        # A picture of up to 256 colours from a slot of pixels of the data pack (DataPacks).
        return define_picture_of_pack_pixels(name, opts) if opts[:places].is_a?(DSL::PackSlot) && opts[:places].shape == :pixels

        # Asked before a pack left out is read, since a pose or a picture with no pixels can name
        # a slot of colors too.
        kind = picture_kind(opts, block)
        return refuse_pack_pose_options!(name, opts) if kind == :pack_pose

        refuse_picture_without_pixels!(name, opts) if kind == :data && !opts.key?(:data)

        # Kept so a font can cut the picture by its tiles (PictureFonts#declare_strip_piece).
        @pack_picture_options[name] = opts if opts[:places].is_a?(DSL::PackSlot) && opts[:places].one_tile?
        # A slot of the game's data pack in colors: or places: is read here (DataPacks), or, in a
        # build that reads its pack as the game starts, read from the pack then.
        if pack_left_out? && !block && [opts[:colors], opts[:places]].any?(DSL::PackSlot)
          return define_picture_from_start_file(name, opts)
        end

        places_from_pack = opts[:places].is_a?(DSL::PackSlot)
        opts = opts_with_pack_slots_read(name, opts)
        one_source_of_pixels!(name, opts, block)
        # colors: beside shading: has an error of its own (#define_shaded_image).
        refuse_unknown_picture_options!(name, kind, kind == :shading ? opts.except(:colors) : opts)
        # A list given by name keeps its name with the picture (IR::Assets::Image#colors_name).
        colors_name = opts[:colors] if opts[:colors].is_a?(Symbol)
        opts = opts.merge(colors: declared_colors_for_image!(name, colors_name, first_solid: solid)) if colors_name
        case kind
        when :art
          define_ascii_image(name, opts, colors_name: colors_name, &block)
        when :pieces
          define_pieced_image(name, pieces: opts[:pieces], colors: opts[:colors], colors_name: colors_name, size: opts[:size])
        when :shading
          define_shaded_image(name, places: opts[:places], width: opts[:width], height: opts[:height],
                                    shading: opts[:shading], colors: opts[:colors])
        when :places
          define_placed_image(name, places: opts[:places], width: opts[:width], height: opts[:height],
                                    colors: opts[:colors], colors_name: colors_name, places_from_pack: places_from_pack,
                                    first_color_solid: solid, declared_first_color_solid: solid)
        when :file
          bmp = Graphics::Image.load(resolve_asset_path(opts[:from]), width: opts[:width], height: opts[:height],
                                                            transparent: opts.fetch(:transparent, false))
          define_pixel_image(name, width: bmp.width, height: bmp.height, data: bmp.data,
                                   transparent: bmp.transparent, colors: opts[:colors], colors_name: colors_name)
        when :data
          width, height, data = pixels_from_rows(name, width: opts[:width], height: opts[:height], data: opts[:data])
          define_pixel_image(name, width: width, height: height, data: data,
                                   transparent: opts[:transparent], colors: opts[:colors], colors_name: colors_name)
        end
      end

      # Which of PICTURE_KINDS a picture is, from what gives its pixels. The one the game paints is
      # told apart before this (#image). A pose from the pack that lacks its `frame:` is still
      # one, by the options only such a pose takes. A picture that nothing else claims is one of
      # `data:`.
      private def picture_kind(opts, block)
        return :art if block
        return :pieces if opts[:pieces]
        return :shading if opts.key?(:shading)
        return :places if opts[:places]
        return :file if opts[:from]

        pose = !opts.key?(:data) && !opts.key?(:first_tile) &&
               opts.keys.any? { |key| %w[tiles origin bank banks].include?(key.to_s) }
        pose ? :pack_pose : :data
      end

      # Whether +opts+, of a picture whose `tiles_from:` was written as nil, leave it with no way
      # to its pixels but a set of tiles. A border is a whole picture, so never one of a set.
      private def needs_tile_set?(opts)
        !@reading_picture_aside && !opts.keys.intersect?(%i[data from places shading colors tiles])
      end

      private def refuse_tile_pose_without_set!(name, opts)
        refuse_unknown_picture_options!(name, opts.key?(:first_tile) ? :tile_pose_of_frame : :tile_pose, opts)
        rest = if opts.key?(:first_tile)
                 "frame: pack[:frames].frame(0, layout: FRAME), first_tile: 0x40, origin: [8, 16]"
               else
                 "pieces: [[0, 0, 0]]"
               end
        raise ArgumentError, "image :#{name} takes its tiles from a set of sprite_tiles, and has no tiles_from:. To " \
                             "fix this, name the set, like `image :#{name}, tiles_from: :ball_tiles, #{rest}`."
      end

      # Refuses an option that a picture of +kind+ (PICTURE_KINDS) does not take, which would else
      # be ignored and the picture drawn wrong. In art drawn in text a String key of one character
      # is in its map; every other String is a mistake. The options left out are gone already
      # (#options_given). +example+ shows the call, where the list of options is not enough.
      private def refuse_unknown_picture_options!(name, kind, opts, example: nil)
        picture = PICTURE_KINDS.fetch(kind)
        unknown = opts.keys.reject do |key|
          picture.options.include?(key) || (kind == :art && key.is_a?(String) && key.length == 1)
        end
        return if unknown.empty?

        raise ArgumentError, "image :#{name} was given #{option_names(unknown)}. #{picture.words.capitalize} does " \
                             "not take #{unknown.one? ? 'that option' : 'those options'}. It takes " \
                             "#{options_taken_words(picture, unknown, opts)}. " \
                             "#{option_fix_words(unknown, picture.options, opts)}#{" For example, #{example}." if example}"
      end

      # Nothing gives the picture its pixels, so no list of the options one kind takes can help,
      # and an option that another such kind takes (size:, of a picture of pieces) is not at fault.
      private def refuse_picture_without_pixels!(name, opts)
        takes = PICTURE_KINDS.values_at(:painted, :art, :pieces, :shading, :places, :file, :data).flat_map(&:options)
        unknown = opts.keys - PICTURE_KINDS.fetch(:data).options
        of_no_kind = unknown - takes - PIXEL_OPTIONS
        named = of_no_kind.empty? ? unknown - PIXEL_OPTIONS : of_no_kind
        start = named.empty? ? "image :#{name} has no pixels." : "image :#{name} was given #{option_names(named)}."
        if named.any? && strings_of_options?(named, PIXEL_OPTIONS)
          raise ArgumentError, "#{start} #{option_fix_words(named, PIXEL_OPTIONS, opts)}"
        end

        # A border is a whole picture, so it cannot be a pose of a set of tiles.
        ways = "data:, from:, places:, pieces:#{@reading_picture_aside ? ' or frame:' : ', tiles_from: or frame:'}"
        raise ArgumentError, "#{start}#{' Nothing gives the picture its pixels.' if named.any?} To give them, " \
                             "use #{ways}, or draw the picture in text."
      end

      # Options as the author wrote them: a Symbol key as `name:`, a String key in its quotes.
      private def option_names(keys) = keys.map { |key| key.is_a?(Symbol) ? "#{key}:" : key.inspect }.join(", ")

      private def options_taken_words(picture, unknown, opts)
        *others, last = picture.options.map { |option| "#{option}:" }
        takes = others.empty? ? last : "#{others.join(', ')} and #{last}"
        # A picture told first_color_solid: true takes no shading.
        return "#{takes}#{picture.note}" if picture.note_for.nil?

        slip = unknown.any? { |key| close_to_option?(key, picture.note_for) }
        slip && note_usable?(picture.note_for, opts) ? "#{takes}#{picture.note}" : takes
      end

      # Whether the option a note names can be taken here: a picture told first_color_solid: true
      # takes no shading, and a border is no pose of a set of tiles.
      private def note_usable?(option, opts)
        option == :tiles_from ? !@reading_picture_aside : !opts[:first_color_solid]
      end

      # Whether +key+ is +option+, or a slip in typing it.
      private def close_to_option?(key, option)
        key.to_s == option.to_s || DidYouMean::SpellChecker.new(dictionary: [option.to_s]).correct(key.to_s).any?
      end

      private def strings_of_options?(keys, options) = keys.all? { |key| key.is_a?(String) && options.include?(key.to_sym) }

      private def option_fix_words(unknown, known, opts)
        if strings_of_options?(unknown, known | PIXEL_OPTIONS)
          # With the colon, one that cannot go beside the others would only be refused again.
          return "To fix this, remove #{option_names(unknown)}." if unknown.any? { |key| cannot_join?(key.to_sym, opts) }

          return "To fix this, write #{option_names(unknown.map(&:to_sym))} and not #{option_names(unknown)}."
        end

        fix = if unknown.one?
                "To fix this, correct the name of the option, or remove it."
              else
                "To fix this, correct the names of the options, or remove them."
              end
        return fix if unknown.grep(String).empty?

        "A String key is only for the characters of a picture drawn in text. #{fix}"
      end

      private def cannot_join?(option, opts)
        return false unless PIXEL_OPTIONS.include?(option)

        (PIXEL_OPTIONS & opts.keys).any? do |given|
          !PIXEL_OPTION_PAIRS.include?([option, given]) && !PIXEL_OPTION_PAIRS.include?([given, option])
        end
      end

      private def refuse_false_pixel_option!(name, opts)
        option = PIXEL_OPTIONS.find { |pixel_option| opts[pixel_option] == false } or return

        raise ArgumentError, "image :#{name} was given #{option}: false. To fix this, give #{option}: a value, " \
                             "or leave it out."
      end

      private def refuse_from_beside_data!(name, opts)
        return unless opts[:from] && opts.key?(:data)

        raise ArgumentError, "image :#{name} was given both from: and data:. A picture is drawn from one of " \
                             "them. To fix this, remove one of the two."
      end

      # `data:` given as rows of pixels, an Array of Arrays, as code that draws a picture makes
      # them: the width and height read from the rows, and the pixels in one Array. A flat
      # `data:` is returned as it was given, with its +width+ and +height+.
      private def pixels_from_rows(name, width:, height:, data:)
        return [width, height, data] unless data.is_a?(Array) && data.any?(Array)

        refuse_uneven_pixel_rows!(name, data)
        across = data.first.length
        { "width" => [width, across, "wide"], "height" => [height, data.length, "high"] }.each do |setting, (given, found, how)|
          next if given.nil? || given == found

          raise ArgumentError, "image :#{name} was given #{setting}: #{given}, but the rows of data: make a " \
                               "picture #{found} #{how}. Leave out width: and height: with rows."
        end
        [across, data.length, data.flatten(1)]
      end

      private def refuse_uneven_pixel_rows!(name, rows)
        unless rows.all?(Array)
          raise ArgumentError, "image :#{name}: data: mixes rows and pixels. Give rows, each an Array of " \
                               "pixels, or one Array of pixels with width: and height:."
        end

        across = rows.first.length
        other = rows.index { |row| row.length != across } or return
        length = rows[other].length
        raise ArgumentError, "image :#{name}: row #{other + 1} of data: has #{length} #{length == 1 ? 'pixel' : 'pixels'}, " \
                             "and row 1 has #{across}. Every row must have the same number of pixels."
      end

      # `image ..., first_color_solid: true`: place 0 of the picture shows its list's first colour,
      # as a background's told so does. It is for a picture of places drawn from a list the game
      # names.
      private def refuse_bad_image_first_color_solid!(name, opts)
        value = opts[:first_color_solid]
        unless [true, false, nil].include?(value)
          raise ArgumentError, "image :#{name} was given first_color_solid: #{value.inspect}. It takes true or false."
        end
        return false unless value

        by_places = opts[:places] && !opts.values_at(:tiles_from, :frame, :from, :shading, :pieces).any? &&
                    !(opts[:places].is_a?(DSL::PackSlot) && opts[:places].shape == :pixels)
        return true if by_places && opts[:colors].is_a?(Symbol)

        raise ArgumentError, "image :#{name} was given first_color_solid: true. That setting is for a picture given " \
                             "places: and a list of colors by name (colors: :sea). To fix this, give the picture " \
                             "both, or leave out first_color_solid:."
      end

      # The rest of `image ..., first_color_solid: true`, once the whole program is declared: a
      # sprite cannot show such a picture, and a background that draws one paints its place 0 under
      # the sprites, as one told `first_color_solid: true` does. A console whose build draws no
      # first colour refuses the picture instead (Console::Questions), so nothing changes there.
      private def finalize_solid_pictures
        # With the refusal lifted (Console::Answers.lifting_refusals) the picture is asked for
        # whole, so its backgrounds are marked as on a console that draws its first colour.
        return unless @console.draws_solid_first_colour || Console::Answers.refusal_lifted?(:background, :solid_first_color)

        nodes = @program.walk.to_a
        solid = nodes.select { |node| node.kind == :bitmap && node.declared_first_color_solid }.to_set(&:name)
        return if solid.empty?

        refuse_sprite_of_solid_picture!(nodes, solid)
        nodes.each do |node|
          next unless node.kind == :background && !node.bar? && node.tiles.any? { |tile| solid.include?(tile) }

          node.first_color_solid = true
        end
      end

      private def refuse_sprite_of_solid_picture!(nodes, solid)
        nodes.each do |node|
          next unless node.respond_to?(:poses)

          picture = node.poses.find { |pose| solid.include?(pose) } or next
          raise ArgumentError,
                "A sprite shows the picture :#{picture}, which is told first_color_solid: true. " \
                "Color 0 of a sprite is see-through, so a sprite cannot show it. To fix this, show a " \
                "picture without first_color_solid:."
        end
      end

      # Sets the border round the game's screen, on a console that shows the game's screen in the
      # middle of a bigger one.
      #
      # It is for a game laid out for the Game Boy Color and built for the Advance with `variants:
      # { gba: :color_screen }`. It takes what `image` takes, without a name, since a game has one
      # border. The middle of the picture is never seen: the game's screen is drawn there. A game
      # that declares none gets VBlank's own border. A build that shows the game's screen whole
      # draws no border, and the game builds the same bytes there as without one.
      #
      # ```ruby
      # border from: "border.png"                     # a picture of the whole 240x160 screen
      # border "#" => :blue, "." => :cyan do          # or a pattern, repeated across it
      #   <<~ART
      #     #.
      #     .#
      #   ART
      # end
      # ```
      #--
      # See Console::AdvanceKit::COLOR_SCREEN. What a border can hold is checked on every build,
      # so a game hears about a wrong one wherever it is built (Graphics::Border.refuse_unusable!).
      #++
      def border(opts = {}, &block)
        refuse_verb_in_scene_setup!(:border, :game)
        if @border_said
          raise ArgumentError, "The game says `border` twice. A game has one border. To fix this, remove one " \
                               "of the two."
        end

        @border_said = true
        refuse_border_of_no_whole_picture!(opts)
        node = read_border_picture { image(:__border, opts, &block) }
        whole = @console.whole_screen_size
        Graphics::Border.refuse_unusable!(width: node.width, height: node.height, pixels: node.pixels,
                                          transparent: node.transparent, whole: whole)
        return nil unless whole

        @program.border = node.pixels
        @program.border_size = [node.width, node.height]
        nil
      end

      private def refuse_border_of_no_whole_picture!(opts)
        if opts[:from].is_a?(Array) || opts[:from].is_a?(DSL::List)
          raise ArgumentError, "border was given from: an Array. That is a picture the game paints, and a border " \
                               "does not change. To fix this, give from: an image file, or give data:, or draw the " \
                               "border in text."
        end
        return if opts[:tiles_from].nil?

        raise ArgumentError, "border was given tiles_from:. That makes a pose of a set of sprite_tiles, and a border " \
                             "is a whole picture. To fix this, give from: an image file, or give data:, or draw the " \
                             "border in text."
      end

      # A border is a picture with no name of the game's, so an error about it says `border`.
      private def read_border_picture(&block)
        read_picture_aside(&block)
      rescue ArgumentError => error
        # `image :__border, from: ...` in an example is written `border from: ...`.
        message = error.message.gsub("`image :__border, ", "`border ").gsub(/(?:image )?:__border\b/, "border")
        raise error.exception(message), cause: error.cause
      end

      # Draws a picture, made with `image`, at a place on the screen.
      #
      # The place can be a variable, for a moving object, or a fixed number. Keep it on screen: the
      # parts of a picture that are off screen are not clipped when the game runs.
      #
      # ```ruby
      # blit :friend, :ball_x, :ball_y
      # ```
      #
      # To choose one of a set by a number the game works out, give the pictures as a list and say
      # what chooses with `showing:`. Use it for a face that watches you, a machine in four stages
      # of wreckage, a dial drawn as a strip, or a portrait picked by who is speaking. The pictures
      # must all be the same size. A number outside the set draws nothing, so a value that is still
      # settling, or one that ran off the end, leaves the screen alone instead of drawing the wrong
      # picture.
      #
      # ```ruby
      # blit [:calm, :hurt, :dying], 100, 4, showing: damage
      # ```
      #
      # * `name` - the picture's name, or a list of names for `showing:`.
      # * `x` and `y` - the top left corner, in pixels from the top left of the screen.
      # * `showing:` - the number that picks one picture of a list, counting from 0.
      def blit(name, x, y, showing: nil)
        x = DSL::Value.whole(x)
        y = DSL::Value.whole(y)
        return blit_one_of(name, x, y, showing) if name.is_a?(Array)

        unless showing.nil?
          raise ArgumentError,
                "blit :#{name} was given showing:, but it draws one picture. showing: picks between " \
                "several, so give it a list: blit [:#{name}, :other], #{x}, #{y}, showing: ..."
        end
        record(Build.blit(name, DSL::Value.node_for(x), DSL::Value.node_for(y), written_as: @blits_written_as))
        ensure_var(x)
        ensure_var(y)
      end

      # Gives the same picture facing the other way, without drawing it twice.
      #
      # "Left is the right one, backwards" is how nearly every 2D game faces a character, and this
      # says it without drawing or exporting the art twice. It gives back a picture name like any
      # other, so it fits wherever a picture name goes: `facing:`, `frames:`, `drawn_as` or a plain
      # `blit`. A whole animation turns round at once: give a list and get a list back.
      #
      # ```ruby
      # sprite :hero, at: [100, 60],
      #        facing: { right: :hero_right, left: mirror(:hero_right) }
      #
      # WALK = [:walk_r1, :walk_r2, :walk_r3]
      # sprite :hero, at: [100, 60], rate: 6,
      #        facing: { right: WALK, left: mirror(WALK) }
      # ```
      #
      # On `screen :tiled` a mirrored picture costs no sprite memory, because the console can draw
      # an object reversed for nothing, so a character that faces both ways takes a third less. It
      # also notices art that is already a mirror, so a game that drew both ways by hand gets the
      # same saving. On `screen :bitmap` there is no such hardware, so a mirrored picture is drawn
      # like any other, and this saves you the art and not the memory.
      #
      # * `names` - one picture name, several, or a list of them.
      #
      # Returns a name for one, or a list of names for several.
      def mirror(*names) = turned_images(names, :mirrored)

      # Gives the same picture turned top to bottom, as `mirror`'s other way.
      #
      # Use it for a reflection in water, a stalactite drawn from a stalagmite, or an arrow that
      # points up or down. It gives back a picture name, or a list for a list, as `mirror` does,
      # and the two combine: `mirror(upside_down(:arrow))` is the arrow turned both ways. On
      # `screen :tiled` the turned picture costs no sprite memory, the same as a mirrored one.
      #
      # ```ruby
      # image :spike_up, from: "spike.png", width: 8, height: 8
      # sprite :spike, at: [x, y], facing: { up: :spike_up, down: upside_down(:spike_up) }
      # ```
      #
      # * `names` - one picture name, several, or a list of them.
      def upside_down(*names) = turned_images(names, :upside_down)

      # Makes a colour from red, green and blue amounts from 0 to 31 each.
      #
      # A number outside that range is an error, to catch mistakes early.
      #
      # ```ruby
      # fill_rect 50, 50, 30, 20, rgb(31, 31, 0)   # yellow
      # ```
      def rgb(r, g, b)
        Graphics::Color.rgb(*[r, g, b].map { |amount| DSL::Value.whole(amount) })
      end

      # Makes a colour from red, green and blue amounts from 0 to 255 each, as most art tools show
      # them.
      #
      # The console keeps 32 amounts of each, so each one is rounded down to the nearest of those.
      #
      # ```ruby
      # fill_rect 50, 50, 30, 20, rgb8(255, 128, 0)   # orange
      # ```
      def rgb8(r, g, b)
        Graphics::Color.rgb8(*[r, g, b].map { |amount| DSL::Value.whole(amount) })
      end

      # Makes a colour from a name, a hex string or a raw 15-bit value.
      #
      # ```ruby
      # color(:red)
      # color("#00FF00")
      # ```
      def color(value)
        Graphics::Color.resolve(value)
      end

      # Declares a named list of colours that no picture owns, for a sprite to be drawn with
      # instead of its own.
      #
      # It is laid out the way a picture's own `colors:` list is, see-through first. A list is
      # matched to a picture by place: a pixel drawn in the second colour of the ship's list is
      # drawn in the second colour of this one. So the shape and the shading stay as drawn and only
      # the colours move, which is what a character flashing while it cannot be hit looks like.
      #
      # ```ruby
      # image :ship, from: "ship.png", colors: [:transparent, :white, :blue, :navy]
      # colors :hurt, [:transparent, :yellow, :orange, :red]
      # ship.draw_with :hurt
      # ```
      #
      # The colours can come from the data pack, as a slot of colours or one bank of it. A retail
      # game repaints a sprite by writing other colours over its palette, and the colours it writes
      # are its own data.
      #
      # ```ruby
      # colors :logo_cycle_3, pack[:logo_colors].bank(3, size: 11)
      # ```
      #
      # * `name` - the list's name, as a symbol.
      # * `list` - 2 to 16 colours, the first meaning see-through, or a slot of the data pack.
      #
      # Returns the name.
      #--
      # Everything that takes a list's name takes a pack list (DataPacks#pack_color_list). A build
      # that reads its pack as the game starts does not hold those colours, and the list then
      # holds a marker for each (DataPacks#pack_colors_read_at_start).
      #++
      def colors(name, list)
        refuse_bad_color_list_name!(name)
        list = pack_color_list(name, list) if list.is_a?(DSL::PackSlot)
        unless list.is_a?(Array) && list.length.between?(2, PICTURE_COLORS)
          raise ArgumentError,
                "colors :#{name} needs a list of 2 to #{PICTURE_COLORS} colors, the first meaning see-through. " \
                "Got #{list.inspect}."
        end

        @color_lists[name] = list.map { |c| c == :transparent ? 0x0000 : list_color(c) }
        name
      end

      # Gives the name of the list of colours a picture is drawn from, for a picture whose list
      # the game did not write down itself.
      #
      # An example is a pose that takes its colours from the bank its frame names, which is in the
      # player's copy. A sprite told to draw with that name (Sprite#draw_with) follows `recolor` of
      # that list.
      #
      # ```ruby
      # part = sprite :part_12, at: [80, 40]
      # part.draw_with colors_name_of(:part_12)      # so it follows `recolor` of that list
      # ```
      #
      # * `picture` - a picture declared with `image` and given a list by name.
      #
      # Returns the list's name, as `colors` declared it.
      #--
      # A build that reads its pack as the game starts does not know which list that is, and hands
      # back a name standing for it (PackPoses#pose_list_stand_in): a sprite told to draw_with it
      # follows whichever list the player's file picks.
      #++
      def colors_name_of(picture)
        image = @pictures.fetch(picture) do
          raise ArgumentError, "colors_name_of :#{picture} names no picture. Declare it first with `image :#{picture}, ...`."
        end
        image.colors_name or
          raise ArgumentError, "colors_name_of needs a picture drawn from a list that has a name, and image :#{picture} " \
                               "was given its colors themselves. To fix this, declare the list with `colors` and give " \
                               "the picture its name, like `image :#{picture}, ..., colors: :hero`."
      end

      # The colours of the `colors` lists +names+, for a sprite showing +poses+ to be drawn
      # with — checked against the sprite, since a list is matched to its pictures by place.
      # Called by a sprite or a pool told `draw_with`; +subject+ is what the error calls it.
      # Hook behind `draw_with` on a sprite and on a pool instance: checks the lists named against the sprite's own. Documented on `colors` and `draw_with`.
      def colors_to_draw_with(names, poses:, subject:)  # :nodoc:
        own = shared_pose_colors!(poses, subject)
        refuse_draw_with_banked_pose!(subject) if own.length > PICTURE_COLORS
        names.map do |name|
          list = @color_lists.fetch(name) do
            raise ArgumentError,
                  "#{subject} was told to draw_with :#{name}, which is not a list of colors. " \
                  "Declare it first with `colors :#{name}, [:transparent, ...]`."
          end
          unless list.length >= own.length
            raise ArgumentError,
                  "#{subject} was told to draw_with :#{name}, which has #{list.length} colors. The sprite's own " \
                  "list has #{own.length}, and each place in it needs a color at the same place in :#{name}. " \
                  "Give :#{name} #{own.length} colors or more."
          end
          refuse_ambiguous_color_places!(own: own, swapped: list, name: name, poses: poses, subject: subject)
          list
        end
      end

      # The same, for a sprite or pool whose poses are drawn from several lists and which was told
      # to draw every one of them with the list +names+ holds (#list_for_every_pose_list!). Each
      # pose swaps place for place into it, so the list is checked against each pose's own list.
      # Called by a sprite and a pool when a `draw_with` hash draws every list with one other list; documented on `draw_with`.
      def colors_to_draw_across_lists(names, poses:, subject:)  # :nodoc:
        groups = poses.group_by { |pose| colors_drawn_from(pose) }.values
        names.map do |name|
          groups.map { |group| colors_to_draw_with([name], poses: group, subject: subject).first }.first
        end
      end

      # Whether +lists+ (a hash `draw_with` was given) draws every list with one other list:
      # `{ warm: :white, cold: :white }`. A hash that draws each list with itself follows them.
      # Asked by a sprite and a pool when a `draw_with` hash draws every list with one other list; documented on `draw_with`.
      def one_list_for_pose_lists?(lists)  # :nodoc:
        lists.is_a?(Hash) && !lists.empty? && lists.values.uniq.one? && lists.any? { |own, with| own != with }
      end

      # A sprite or pool told to draw every list its poses are drawn from with one other list, given
      # as a hash (`draw_with({ warm: :white, cold: :white })`): hands back the name of that list.
      #
      # A swap goes by place, so one list lines up with poses of any list: a pose's pixel at place 3
      # shows the colour at place 3 of the other list. That is what a console's own games do to
      # flash one enemy white: they name a white palette in that object's sprite entries for a few
      # frames, whichever palette its kind is drawn in. Each list must be named, so that a game
      # that later gives the sprite a pose of a new list is told, rather than shown it unchanged.
      # A hash that draws the lists with different lists is refused: one number picks a sprite's
      # other colours, and poses of several lists would need a number each.
      # Called by a sprite and a pool when a `draw_with` hash draws every list with one other list; documented on `draw_with`.
      def list_for_every_pose_list!(lists, poses:, showing:, subject:)  # :nodoc:
        unless showing.nil?
          raise ArgumentError, "#{subject} was told to draw_with a list for each of its lists and showing:. " \
                               "showing: picks one of several lists by a number, and a hash names one list. " \
                               "To fix this, leave out showing:."
        end
        refuse_swapping_unplaced_pixels!(poses, subject)
        with = lists.values.first
        if poses.any? { |pose| @poses_in_frame_bank_colors&.include?(pose) }
          own = lists.keys.first
          raise ArgumentError, "#{subject} was told to draw_with #{own.inspect} => #{with.inspect}, and this build reads " \
                               "its pack as the game starts. Such a sprite can follow each list its pictures are drawn " \
                               "from, like `#{own.inspect} => #{own.inspect}`. To fix this, follow the list and change its " \
                               "colors with `recolor`. Or build the game all-in-one."
        end
        drawn = poses.map { |pose| list_drawn_from(pose).first }.uniq
        named = drawn.compact.map { |name| ":#{name}" }
        if lists.size > 1 && lists.all? { |own, other| own == other }
          raise ArgumentError, "#{subject} was told to draw_with #{lists.inspect}, which follows each list. The things " \
                               "of a pool cannot follow their lists yet. To fix this, draw all the lists with one list, " \
                               "like `draw_with({ #{lists.keys.map { |own| "#{own}: :white" }.join(', ')} })`. Or use a " \
                               "sprite for each thing."
        end
        unless lists.values.uniq.one?
          raise ArgumentError, "#{subject} was told to draw_with #{lists.inspect}. A sprite can draw all its lists " \
                               "with one list, but it cannot draw each list with a different list. To fix this, " \
                               "give each list the same list, like `draw_with({ #{lists.keys.map { |own| "#{own}: #{with.inspect}" }.join(', ')} })`."
        end
        unknown = lists.keys.find { |own| !(own.is_a?(Symbol) && drawn.include?(own)) }
        if unknown
          raise ArgumentError, "#{subject} was told to draw_with #{unknown.inspect} => #{with.inspect}, and none of its " \
                               "pictures is drawn from a list named #{unknown.inspect}. Its pictures are drawn from " \
                               "#{named.empty? ? 'no list that has a name' : named.join(' and ')}. To fix this, name " \
                               "one of those lists."
        end
        missing = drawn - lists.keys
        unless missing.empty?
          left_out = missing.map { |name| name ? ":#{name}" : "a list given as its colors" }
          raise ArgumentError, "#{subject} was told to draw_with #{lists.inspect}, and it also shows pictures drawn from " \
                               "#{left_out.join(' and ')}. A list that is left out is not drawn with #{with.inspect}. " \
                               "To fix this, name each list its pictures are drawn from, like `draw_with({ " \
                               "#{drawn.map { |own| "#{own || 'own'}: #{with.inspect}" }.join(', ')} })`. Give a picture its " \
                               "list by name with `image ..., colors: :name`."
        end
        with
      end

      # A sprite told to follow the lists its poses are drawn from (HardwareSprite#draw_with given a
      # hash): +lists+ names each list to follow, drawn with itself. The object +node+ then names
      # them (IR::Nodes::Object#follows_each), and a pose drawn from one shows what that list holds.
      #
      # Each list is followed, never swapped for another: a sprite's other colours are picked by
      # one number for the whole sprite, and poses of several lists would need a number each.
      #
      # A sprite whose poses are all of one list has nothing to tell apart, and this hands back the
      # name of that list for an ordinary `draw_with` of it. nil otherwise.
      # Called by a sprite's handle when `draw_with` is given a hash; documented on `draw_with`.
      def follow_pose_lists(node, lists, poses:, showing:, subject:)  # :nodoc:
        unless showing.nil?
          raise ArgumentError, "#{subject} was told to draw_with a list for each of its lists and showing:. A sprite " \
                               "follows each list or leaves it as drawn, and nothing is picked by a number. To fix " \
                               "this, leave out showing:."
        end
        refuse_swapping_unplaced_pixels!(poses, subject)
        if poses.any? { |pose| @poses_in_frame_bank_colors&.include?(pose) }
          return follow_lists_chosen_at_start(node, lists, poses: poses, subject: subject)
        end

        drawn = poses.map { |pose| list_drawn_from(pose).first }.uniq
        named = drawn.compact.map { |name| ":#{name}" }
        lists.each do |own, with|
          unless own.is_a?(Symbol) && drawn.include?(own)
            raise ArgumentError, "#{subject} was told to draw_with #{own.inspect} => #{with.inspect}, and none of its " \
                                 "pictures is drawn from a list named #{own.inspect}. Its pictures are drawn from " \
                                 "#{named.empty? ? 'no list that has a name' : named.join(' and ')}. To fix this, name " \
                                 "one of those lists."
          end
          next if with == own || drawn.one?

          raise ArgumentError, "#{subject} shows pictures drawn from #{drawn.length} lists of colors, and it was told " \
                               "to draw the list :#{own} with #{with.inspect}. Such a sprite can follow each of its " \
                               "lists, or draw all of them with one other list. It cannot draw only some of them with " \
                               "another list. To fix this, write `#{own}: :#{own}`, and change the colors with " \
                               "`recolor :#{own}, ...`. Or give every list the same list, like `draw_with({ " \
                               "#{drawn.compact.map { |name| "#{name}: #{with.inspect}" }.join(', ')} })`."
        end
        return lists.values.first if drawn.one?

        node.follows_each = ((node.follows_each || []) + lists.keys).uniq
        (@pose_list_followers ||= []) << node
        nil
      end

      # The lists a background's tiles were drawn from, each once, in the order first met — what
      # its other colours are matched against, list by list. Every tile has to have been given
      # one, for the same reason a sprite's pictures do (see #shared_pose_colors!). Each is the
      # name it was declared under and its colours (#list_drawn_from), so two lists named apart
      # are two lists whatever they hold. A tile given the colours themselves is drawn from the
      # list of the layer that holds them, where one does (IR::Nodes::Background#recolored_list_of);
      # where two named apart hold them, nothing names which, and the game is told.
      # Asked by a background drawn from several lists while it works out which list is which; behind `draw_with` on a background.
      def lists_drawn_from(poses, subject:)  # :nodoc:
        refuse_swapping_unplaced_pixels!(poses, subject)
        unless poses.all? { |pose| colors_drawn_from(pose) }
          raise ArgumentError,
                "#{subject} was told to draw_with other colors, but some of its tiles have no `colors:` list. " \
                "Other colors swap a tile's own colors by their places in its list. To fix this, give each " \
                "tile a `colors:` list with `image ..., colors:`."
        end

        lists = poses.map { |pose| list_drawn_from(pose) }.uniq
        named = lists.select(&:first)
        lists.reject do |name, colors|
          next false if name

          alike = named.select { |_, own| own == colors }.map(&:first)
          refuse_unnamed_colors_of_two_lists!(subject, alike) if alike.length > 1
          alike.one?
        end
      end

      # The colours one picture was drawn from, or nil where the framework worked them out. A
      # picture painted from a list is drawn from the one it was given.
      # Asked by a background drawn from several lists while it works out which list is which; behind `draw_with` on a background.
      def colors_drawn_from(pose) = @painted_colors[pose] || @pictures.fetch(pose).colors  # :nodoc:

      # ...as the list it was drawn from: the name it was declared under, nil for colours given
      # themselves, and its colours (IR::Assets::Image#list_drawn_from).
      # Asked by a background drawn from several lists while it works out which list is which; behind `draw_with` on a background.
      def list_drawn_from(pose)  # :nodoc:
        return [@painted_colors_names[pose], @painted_colors[pose]] if @painted_colors.key?(pose)

        @pictures.fetch(pose).list_drawn_from
      end

      # The name of the list +pose+ was drawn from, as the game named it: for a tile's copy that keeps
      # black as a colour, its picture's (Tiled#solid_black_image), since the copy of a picture of
      # colours in a list read as the game starts has no list name of its own. Public for
      # DSL::Background#refuse_unfollowed_changing_list!, which refuses alike both ways by it.
      # Asked by a background drawn from several lists while it works out which list is which; behind `draw_with` on a background.
      def list_name_drawn_from(pose) = list_drawn_from(solid_black_source(pose) || pose).first  # :nodoc:

      # A list declared with `colors`, as a picture given it by name holds it: see-through first.
      # nil for a name nothing declared.
      # Asked by a background drawn from several lists while it works out which list is which; behind `draw_with` on a background.
      def declared_colors(name)  # :nodoc:
        list = @color_lists[name]
        list && [0x0000, *list.drop(1)]
      end

      # The list +name+ with every colour as declared, its first too, which a picture told
      # `first_color_solid: true` holds.
      # Asked by a background drawn with a list that changes, to know which of its tiles follow it.
      def colors_as_declared(name) = @color_lists[name]  # :nodoc:

      # The name a picture's list was declared under, where it was one.
      # Asked by a background drawn from several lists while it works out which list is which; behind `draw_with` on a background.
      def name_of_colors(colors) = @color_lists.keys.find { |name| declared_colors(name) == colors }  # :nodoc:

      private

      # A list of more colours than one list holds is a pose of several banks (PackPoses, `banks:`),
      # a list for each bank, which no list of the game's can stand in for.
      def refuse_draw_with_banked_pose!(subject)
        raise ArgumentError,
              "#{subject} was told to draw_with a list of colors, and it shows a pose of several banks of colors " \
              "(banks:). Such a pose has a list for each bank, so one list cannot take their place. To fix this, " \
              "make a pose for each bank with bank:, show each pose with a sprite of its own, and tell that sprite " \
              "to draw_with a list."
      end

      # Tiles of one background given colours that two of its lists, named apart, both hold.
      def refuse_unnamed_colors_of_two_lists!(subject, names)
        named = names.map { |name| ":#{name}" }
        raise ArgumentError,
              "#{subject} has tiles given the colors themselves, and its lists #{named.join(' and ')} hold those " \
              "colors too. Nothing says which list those tiles are drawn from. To fix this, give those tiles " \
              "the list by name, for example `image ..., colors: #{named.first}`."
      end

      # The picture `image` makes in the block, read and handed back rather than declared: a
      # border is not a picture the game draws, so it is no picture of the game's.
      def read_picture_aside
        @reading_picture_aside = true
        yield
        @picture_read_aside
      ensure
        @reading_picture_aside = false
      end

      # A list that holds one colour twice, swapped onto art that recorded no places.
      #
      # Swapping colours goes by place: a pixel at place 1 shows the other list's colour at
      # place 1. A picture given as colours holds no places, so where its own list has the
      # same colour at two of them, a pixel of that colour could have come from either — and
      # the only thing left to do is read it at the first. That draws right as long as the
      # other list agrees about those places, and draws half the pixels wrong when it does
      # not. Palettes lifted off real cartridges repeat a colour often (two blacks, two
      # whites), so this is refused rather than drawn wrong; art given as places names which
      # place each pixel meant and is never in doubt, and so is a picture painted from a list,
      # whose bytes are places.
      #
      # +through+ names the list the sprite really draws with, where +name+ is a set that
      # list is told to hold (see ColorLists#recolor) rather than a list the sprite named.
      #
      # Where the other list is read from the data pack as the game starts, its colours at those
      # places are markers (IR::StartFile), and two markers differ whatever colours the file
      # holds there. The build cannot tell, and nothing in the player's file may stop the game,
      # so the swap is made by the first place, as the all-in-one build makes it wherever it
      # takes the game: the file holds one colour at those places, as the original's own did.
      def refuse_ambiguous_color_places!(own:, swapped:, name:, poses:, subject:, through: nil)
        guessed = poses.reject { |pose| @painted_colors.key?(pose) || @pictures.fetch(pose).places }
        return if guessed.empty?

        drawn = guessed.flat_map { |pose| @pictures.fetch(pose).colors_drawn }
        color, places = (1...own.length).group_by { |place| own[place] }.find do |value, at|
          others = swapped.values_at(*at)
          at.length > 1 && drawn.include?(value) && others.uniq.length > 1 && others.none? { |other| IR::StartFile.marker?(other) }
        end
        return unless color

        raise ArgumentError,
              ambiguous_places_message(color: color, places: places, list: name,
                                   picture: guessed.first, subject: subject, through: through)
      end

      def ambiguous_places_message(color:, places:, list:, picture:, subject:, through: nil)
        spelled = places.map { |place| "place #{place}" }
        both = "#{spelled[0..-2].join(', ')} and #{spelled.last}"
        told = through ? "draws with :#{through}, which was told to hold :#{list}" : "was told to draw_with :#{list}"
        "#{subject} #{told}. Its own list has #{Graphics::Color.name_for(color)} at " \
          "#{both}, and :#{list} has a different color at each of those places. The picture holds a " \
          "color for each pixel, not a place, so nothing records which place a pixel came from. To fix " \
          "this, give :#{list} one color for #{both}. Or give :#{picture} its pixels as places: " \
          "`image :#{picture}, ..., colors: [...], places: [...]`."
      end

      # The one list every picture of a sprite was given, which is what another list swaps
      # by place. Pictures with no list were given their places by the framework, so no
      # other list can line up with them.
      def shared_pose_colors!(poses, subject)
        refuse_swapping_unplaced_pixels!(poses, subject)
        lists = poses.map { |pose| colors_drawn_from(pose) }.uniq
        return lists.first if lists.length == 1 && lists.first

        if lists.compact.length > 1
          raise ArgumentError,
                "#{subject} was told to draw_with other colors, but the pictures it shows were given " \
                "different `colors:` lists. Another list of colors swaps the sprite's own colors by their " \
                "places, so give every picture it shows the same `colors:` list. Or name each of its lists and " \
                "one list to draw them all with, like `draw_with({ hero: :white, cape: :white })`. Or tell a " \
                "sprite to follow each of its lists, like `draw_with({ hero: :hero, cape: :cape })`. Then change " \
                "the colors of a list with `recolor`."
        end
        raise ArgumentError,
              "#{subject} was told to draw_with other colors, but its pictures have no `colors:` list. " \
              "Another list of colors swaps the sprite's own colors by their places in its list. " \
              "To fix this, give each picture it shows the same `colors:` list with `image ..., colors:`. " \
              "If its pictures come from frames_from:, facing_from: or from_aseprite:, give the sprite " \
              "the list instead: `sprite ..., colors: [...]`."
      end

      # A list declared with `colors`, as a picture's own list: its first entry still means
      # see-through, whatever colour it was written as. With +first_solid+ it is a colour like the rest
      # (Nodes::Bitmap#first_color_solid), and the list is kept as declared.
      def declared_colors_for_image!(picture, name, first_solid: false)
        list = @color_lists.fetch(name) do
          raise ArgumentError,
                "image :#{picture} is given colors: :#{name}, which is not a list of colors. " \
                "Declare it first with `colors :#{name}, [:transparent, ...]`."
        end
        first_solid ? list : [:transparent, *list.drop(1)]
      end

      def refuse_bad_color_list_name!(name)
        unless name.is_a?(Symbol)
          raise ArgumentError, "colors needs a name that is a Symbol, like colors :hurt, [...]. Got #{name.inspect}."
        end
        if name == DSL::Recolors::OWN
          raise ArgumentError,
                "colors cannot be named :#{name}. `draw_with :#{name}` means a sprite's own colors. " \
                "Pick a different name."
        end
        refuse_color_list_named_as_bank!(name)
        return unless @color_lists.key?(name)

        raise ArgumentError, "colors :#{name} is declared twice. Give each list of colors its own name."
      end

      # Record a picture's declaration and everything the rest of the build asks about
      # it: its shape, so a sprite can size itself from its art, and its pixels, so
      # `mirror` can turn it round.
      def record_picture(node)
        return @picture_read_aside = node if @reading_picture_aside

        record(node)
        @pictures[node.name] = IR::Assets::Image.of(node)
        @images[node.name] = [node.width, node.height]
      end

      # The two ways a picture can be turned: the verb that asks for each, and the words an
      # error uses for the motion.
      TURNS = Ractor.make_shareable({ mirrored: ["mirror", "turn it round"],  # :nodoc:
                                      upside_down: ["upside_down", "turn it upside down"] })

      # Hand back the turned picture for each of +names+ — one name for one, a list for
      # several — which is the whole of `mirror` and `upside_down`.
      def turned_images(names, way)
        refuse_nil_picture!(TURNS.fetch(way).first, names.flatten)
        one = names.length == 1 && !names.first.is_a?(Array)
        turned = names.flatten.map { |source| turned_image(source, way) }
        one ? turned.first : turned
      end

      # One picture turned +way+, made the first time it is asked for and handed back
      # after that — so turning the same art from two sprites makes one picture, not
      # two. Its visible-pixel box turns with it, so a character built this way
      # collides on the art facing either way. +way+ is :mirrored (left to right, the verb
      # `mirror`) or :upside_down (top to bottom, the verb `upside_down`).
      def turned_image(source, way)
        verb, motion = TURNS.fetch(way)
        @turned_images[[way, source]] ||= begin
          if @painted_colors.key?(source)
            raise ArgumentError,
                  "#{verb} names the picture :#{source}, which the game paints from a list. The build does not " \
                  "know its pixels, so #{verb} cannot #{motion}. To show it turned, paint the turned " \
                  "pixels into a list of its own."
          end
          picture = @pictures[source] ||
                    raise(ArgumentError,
                          "#{verb} names the picture :#{source}, which is not defined. Define it first " \
                          "with `image :#{source}, ...`.")
          name = free_name_after(source, way)
          turned = picture.turned(way)
          node = Build.bitmap(name, width: turned.width, height: turned.height,
                                    pixels: turned.pixels, transparent: turned.transparent,
                                    colors: turned.colors, places: turned.places, colors_name: turned.colors_name,
                                    pieces: turned.pieces, piece_groups: turned.piece_groups,
                                    bank_places: turned.bank_places)
          read_turned_picture_from_start_file(node, source, way)
          pin_declarations { record_picture(node) }
          box_x, box_y, box_w, box_h = @image_bounds[source] || [0, 0, turned.width, turned.height]
          @image_bounds[name] = if way == :mirrored
                                  [turned.width - box_x - box_w, box_y, box_w, box_h]
                                else
                                  [box_x, turned.height - box_y - box_h, box_w, box_h]
                                end
          name
        end
      end

      # A name for a copy of a picture that reads like the picture it came from, and that no
      # other picture has already taken.
      def free_name_after(source, way)
        return :"#{source}_#{way}" unless @images.key?(:"#{source}_#{way}")

        (2..).lazy.map { |n| :"#{source}_#{way}#{n}" }.find { |name| !@images.key?(name) }
      end

      # Draw whichever of +names+ the +showing+ value picks. Written the long way this is
      # a test and a draw per picture, which is what it lowers to anyway — so this is the
      # same work written once, and both backends already know how to do it.
      def blit_one_of(names, x, y, showing)
        if showing.nil?
          raise ArgumentError,
                "blit was given #{names.length} pictures and nothing to pick between them. Say which " \
                "one to draw with showing:, like blit [:#{names.first}, ...], #{x}, #{y}, showing: state."
        end
        raise ArgumentError, "blit was given an empty list of pictures. Name at least one." if names.empty?

        refuse_nil_picture!("blit", names)
        same_size_blit!(names)
        showing = DSL::Value.whole(showing)
        record(Build.blit_pose(names, DSL::Value.node_for(showing), DSL::Value.node_for(x), DSL::Value.node_for(y),
                               written_as: @blits_written_as || :blit))
        ensure_var(x)
        ensure_var(y)
        ensure_var(showing)
      end

      # Records the pictures the block blits as drawn by +verb+, the verb the game wrote, so a
      # message names that one and not `blit`.
      def with_blits_written_as(verb)
        outer = @blits_written_as
        @blits_written_as = verb
        yield
      ensure
        @blits_written_as = outer
      end
      private :with_blits_written_as

      # A list of pictures holding nil, as an Array built from verbs that answered nothing would.
      # +what+ is the verb, and the setting of it, that was given the list.
      private def refuse_nil_picture!(what, names)
        at = names.index(nil) or return

        raise ArgumentError, "#{what} was given a list of pictures that holds nil at place #{at}, counting " \
                             "from 0. Each place must hold the name of a picture made with `image`."
      end

      # Pictures picked between must all be the same size: one is drawn where the last
      # one was, so a smaller one would leave the edges of a bigger one behind.
      def same_size_blit!(names)
        sizes = names.to_h do |picture|
          size = @images[picture] or
            raise ArgumentError,
                  "blit names the picture :#{picture}, which is not defined. Define it first with " \
                  "`image :#{picture}, ...`."
          [picture, size]
        end
        return if sizes.values.uniq.length == 1

        common = sizes.values.tally.max_by { |_size, count| count }.first
        odd = sizes.find { |_picture, size| size != common }
        raise ArgumentError,
              "blit picks between pictures of different sizes. :#{odd.first} is " \
              "#{odd.last[0]}x#{odd.last[1]} and the others are #{common[0]}x#{common[1]}. " \
              "Pictures picked between must all be the same size."
      end

      # Array form of #image: validate the dimensions and pack the pixel colors.
      # +transparent+ (an internal marker color, e.g. from an imported cutout) is
      # left untouched while every other pixel is resolved — otherwise resolving it
      # would mask the marker away — and it's recorded on the bitmap so `blit`
      # skips those pixels, letting the background show through.
      #
      # `transparent: true` is the same thing written the way the art form writes it:
      # pixels written as :transparent are see-through and everything else is a
      # color. That's for art a program builds itself — pictures converted out of
      # some other game's files, say — which arrives as an array rather than as
      # rows of characters, and otherwise had to know the marker color's value.
      def define_pixel_image(name, width:, height:, data:, transparent: nil, colors: nil, colors_name: nil)
        positive_dims!(name, width, height)
        expected = width * height
        unless data.length == expected
          raise ArgumentError,
                "image :#{name} is #{width}x#{height}, so it needs #{expected} pixels. Got #{data.length}."
        end

        transparent = nil if transparent == false
        transparent = TRANSPARENT_PIXEL if transparent == true || (transparent.nil? && data.include?(:transparent))
        data = data.map { |c| c == :transparent ? transparent : c } if transparent == TRANSPARENT_PIXEL
        pixels = data.map { |c| c == transparent ? transparent : Graphics::Color.resolve(c) }.pack("v*")
        given = own_colors(name, colors, pixels, transparent)
        record_picture(Build.bitmap(name, width: width, height: height, pixels: pixels,
                                            transparent: transparent, colors: given, colors_name: colors_name))
        record_visible_bounds(name: name, width: width, height: height, cells: data, transparent: transparent)
      end

      # Places form of #image: the pixels given as numbers into the picture's own list of
      # colors rather than as colors, which is how art made anywhere else on this console
      # arrives — and the only form that can tell one place from another where the list
      # holds the same color twice.
      #
      # The picture still keeps colors for everything that draws it; the places ride along
      # beside them, and only the two things that read a pixel as a NUMBER — the console's
      # sprite and tile storage, and swapping in another list of colors — look at them.
      #
      # +table+ is the picture's colours already worked out, nil where they are worked out from
      # +colors+: a pose of several banks (PackPoses#banks_table) holds a list of sixteen for each
      # bank, which one list of a game's own cannot.
      def define_placed_image(name, places:, width:, height:, colors:, colors_name: nil, pieces: nil, places_from_pack: false,
                              piece_groups: nil, table: nil, bank_places: nil, first_color_solid: false,
                              declared_first_color_solid: false)
        positive_dims!(name, width, height)
        table ||= color_table(name, colors || [])
        refuse_bad_places!(name, places: places, width: width, height: height, table: table)

        pixels, marker = IR::Assets.placed_pixels(places, table, see_through: (first_color_solid ? nil : 0))
        drawn = pixels.unpack("v*")
        record_picture(Build.bitmap(name, width: width, height: height, pixels: pixels,
                                            transparent: marker, colors: table.map { |value| value || 0x0000 },
                                            places: places.pack("C*"), colors_name: colors_name, pieces: pieces,
                                            places_from_pack: places_from_pack, piece_groups: piece_groups, bank_places: bank_places,
                                            first_color_solid: first_color_solid,
                                            declared_first_color_solid: declared_first_color_solid))
        record_visible_bounds(name: name, width: width, height: height, cells: drawn, transparent: marker)
      end

      # A lit picture given as numbers into its shading's colours (see Places#shading): each pixel
      # the place in the shading's `colors:` of its colour, as a game's own art counts into the
      # palette its fade tables are made for. Every place is a colour; none is see-through.
      #
      # A shading finds a pixel's darkening by its colour, so of two places with one colour the
      # first one's darkening is the only one a picture of colours can have. A picture of numbers
      # keeps each pixel's place (Nodes::Bitmap#shading_places), and a face lit by this shading
      # darkens each pixel by its own place's levels. Everything else draws the colours.
      def define_shaded_image(name, places:, width:, height:, shading:, colors:)
        positive_dims!(name, width, height)
        unless colors.nil?
          raise ArgumentError, "image :#{name} was given shading: and colors:. Its places count into the shading's " \
                               "colors. To fix this, give shading: alone."
        end
        shading_node = (@shadings || {})[shading]
        unless shading_node
          raise ArgumentError, "image :#{name} was given places in shading: #{shading.inspect}, and there is no such " \
                               "shading. To fix this, declare it with `shading :#{shading}, colors: [...], levels: [...]` first."
        end
        if shading_node.from_file
          raise ArgumentError, "image :#{name} was given places in shading :#{shading}, and this build reads that " \
                               "shading's colors from the data pack as the game starts. The build must know the colors " \
                               "to make the picture. To fix this, give the picture colors:, or build the game all-in-one."
        end
        expected = width * height
        unless places.is_a?(Array) && places.length == expected
          raise ArgumentError, "image :#{name} is #{width}x#{height}, so it needs #{expected} places. " \
                               "Got #{places.is_a?(Array) ? places.length : 'none'}. A picture lit by its " \
                               "shading's numbers is given as `image :#{name}, width:, height:, shading:, places: [...]`."
        end
        last = shading_node.colors.length - 1
        stray = places.uniq.find { |place| !(place.is_a?(Integer) && place.between?(0, last)) }
        unless stray.nil?
          raise ArgumentError, "image :#{name} has the place #{stray.inspect}. Shading :#{shading} has " \
                               "#{last + 1} colors, so a place is a whole number from 0 to #{last}."
        end

        drawn = places.map { |place| shading_node.colors[place] }
        record_picture(Build.bitmap(name, width: width, height: height, pixels: drawn.pack("v*"),
                                          shading: shading, shading_places: places.pack("v*")))
        record_visible_bounds(name: name, width: width, height: height, cells: drawn, transparent: nil)
      end

      # A picture made of 8x8 PIECES, each where the game puts it, as a cartridge's own sprites are
      # kept: a list of pieces, each [dx, dy, places] — where its top left sits in the picture, and
      # its 64 pixels row by row as places in the `colors:` list, nought see-through. Pieces may
      # overlap; where they do, the one earlier in the list is in front, as a console draws its
      # sprites. The picture is as wide and tall as its pieces reach, to a whole piece, or as
      # +size+ says ([width, height], whole pieces each way) where the game gives one, so
      # pictures of different pieces can be one size. A console that draws sprites
      # from pieces draws it from these ones, rather than cutting the picture on an 8-pixel grid,
      # which can put more pieces on one line than it shows.
      #
      # +piece_groups+ is for pieces cut from bigger ones (PackPoses): how many of them each bigger
      # piece became, in their order (IR::Assets::Image#piece_groups). +table+ is as
      # #define_placed_image takes it.
      def define_pieced_image(name, pieces:, colors:, colors_name: nil, size: nil, piece_groups: nil, table: nil, bank_places: nil)
        refuse_bad_pieces!(name, pieces, colors)
        refuse_bad_pieced_size!(name, size)
        # Out to a multiple of a piece each way, see-through past the pieces: a console that cuts a
        # picture into pieces itself takes one of whole pieces.
        side = ->(own) { Integer.sqrt(own.length) }
        reach = ->(far) { (far + PIECE_SIZE - 1) / PIECE_SIZE * PIECE_SIZE }
        width = reach.call(pieces.map { |dx, _, own| dx + side.call(own) }.max)
        height = reach.call(pieces.map { |_, dy, own| dy + side.call(own) }.max)
        width, height = refuse_pieces_past_size!(name, [width, height], size) if size
        places = Array.new(width * height, 0)
        pieces.each do |dx, dy, own|
          across = side.call(own)
          own.each_with_index do |place, i|
            at = ((dy + (i / across)) * width) + dx + (i % across)
            places[at] = place if places[at].zero?
          end
        end
        kept = pieces.map { |dx, dy, own| [dx, dy, own.pack("C*")] }
        define_placed_image(name, places: places, width: width, height: height, colors: colors,
                                  colors_name: colors_name, pieces: kept, piece_groups: piece_groups, table: table,
                                  bank_places: bank_places)
      end

      PIECE_SIZE = IR::Assets::PIECE_SIZE  # :nodoc:
      BIG_PIECE_SIZE = IR::Assets::BIG_PIECE_SIZE  # :nodoc:
      PICTURE_REACH = 255 # :nodoc: A pose table holds where a piece sits as a byte each way
      MOST_PIECED_SIDE = 256 # :nodoc: Pixels a side of a picture of pieces, which a piece at PICTURE_REACH ends at

      # The size a picture of pieces was given (`size: [width, height]`), or nil where it was given none.
      def refuse_bad_pieced_size!(name, size)
        return nil if size.nil?

        whole = ->(side) { side.is_a?(Integer) && side.between?(PIECE_SIZE, MOST_PIECED_SIDE) && (side % PIECE_SIZE).zero? }
        return size if size.is_a?(Array) && size.length == 2 && size.all?(&whole)

        raise ArgumentError, "image :#{name} was given size: #{size.inspect}. It takes size: [width, height], each a " \
                             "whole number of pieces: #{PIECE_SIZE}, #{PIECE_SIZE * 2}, #{PIECE_SIZE * 3} and so on, " \
                             "up to #{MOST_PIECED_SIDE}."
      end

      # +size+ where the pieces, which reach +reach+ ([width, height]), fit inside it.
      def refuse_pieces_past_size!(name, reach, size)
        return size if reach[0] <= size[0] && reach[1] <= size[1]

        raise ArgumentError, "image :#{name} was given size: #{size.inspect}, and its pieces reach #{reach[0]} pixels " \
                             "across and #{reach[1]} down. To fix this, give a larger size:."
      end

      def refuse_bad_pieces!(name, pieces, colors)
        unless pieces.is_a?(Array) && !pieces.empty?
          raise ArgumentError, "image :#{name} was given pieces: #{pieces.inspect}. Give a list of pieces, " \
                               "each [dx, dy, places], like pieces: [[0, 0, places], [8, 0, places]]."
        end
        pieces.each_with_index do |piece, n|
          dx, dy, own = piece if piece.is_a?(Array)
          big = own.is_a?(Array) && own.length == BIG_PIECE_SIZE * BIG_PIECE_SIZE
          most = PICTURE_REACH - (big ? BIG_PIECE_SIZE : PIECE_SIZE)
          unless piece.is_a?(Array) && piece.length == 3 && [dx, dy].all? { |at| at.is_a?(Integer) && at.between?(0, most) }
            raise ArgumentError, "piece #{n} of image :#{name} is #{piece.inspect}. A piece is [dx, dy, places]: " \
                                 "dx and dy are whole numbers from 0 to #{most}, where the piece's top left is in the picture."
          end
          unless own.is_a?(Array) && (big || own.length == PIECE_SIZE * PIECE_SIZE)
            raise ArgumentError, "piece #{n} of image :#{name} has #{own.is_a?(Array) ? own.length : 'no'} places. " \
                                 "A piece is 8x8 or 16x16, so give it 64 or 256 places, row by row."
          end
          next if Array(colors).empty? # said by refuse_bad_places!, which asks for the list

          last = Array(colors).length - 1
          next if own.all? { |place| place.is_a?(Integer) && place.between?(0, last) }

          raise ArgumentError, "piece #{n} of image :#{name} has a place that its colors: list does not hold. " \
                               "The list holds #{last + 1} colors, so a place is a whole number from 0 to #{last}."
        end
      end

      # A picture gives what its pixels are one way. Art in characters, colors and places are
      # three ways of giving it, and two of them would have to agree with nothing able to
      # check that they did.
      def one_source_of_pixels!(name, opts, block)
        if opts.key?(:shading) && (block || %i[pieces data from transparent].any? { |key| opts.key?(key) })
          raise ArgumentError,
                "image :#{name} was given shading: and another way to say its pixels. A picture lit by its " \
                "shading's numbers takes its pixels from places: alone. Give width:, height:, shading: and places:."
        end
        if opts[:pieces] && (block || %i[places data from width height].any? { |key| opts[key] })
          raise ArgumentError,
                "image :#{name} was given pieces: and another way to say its pixels or its size. A picture " \
                "made of pieces takes its pixels and its size from the pieces. Give pieces: and colors: alone."
        end
        return unless opts[:places]

        if block
          raise ArgumentError,
                "image :#{name} was given places: and art drawn in characters. Art in characters says " \
                "what each pixel is with the character map. To give places instead, write the picture " \
                "with width:, height: and places:."
        end
        other = %i[data from].find { |key| opts[key] } or return

        raise ArgumentError,
              "image :#{name} was given both #{other}: and places:. A picture is drawn from one or " \
              "the other. Give places: for pixels that are numbers into its `colors:` list, or " \
              "#{other}: for pixels that are colors."
      end

      # Every place, checked while the author is still looking at the line that wrote it:
      # the list it counts into, how many there are, and that each one names a color in it.
      def refuse_bad_places!(name, places:, width:, height:, table:)
        if table.empty?
          raise ArgumentError,
                "image :#{name} was given places: and no colors:. A place is a place in a list of " \
                "colors, so give the list too: `image :#{name}, ..., colors: [:transparent, ...], places: [...]`."
        end
        expected = width * height
        unless places.length == expected
          raise ArgumentError,
                "image :#{name} is #{width}x#{height}, so it needs #{expected} places. Got #{places.length}."
        end

        places.uniq.each { |place| drawable_place!(name, place, table) }
      end

      # One place a pixel was drawn at: a place the list holds, and one that draws. Place 0
      # is the see-through one, and a list is free to be see-through there and nowhere else —
      # the console leaves a pixel alone at place 0 and paints it at every other place, so a
      # see-through entry further along the list draws a hole's worth of black instead.
      def drawable_place!(name, place, table)
        unless place.is_a?(Integer) && place >= 0 && place < table.length
          raise ArgumentError,
                "image :#{name} draws at place #{place.inspect}, and its list of colors has " \
                "#{table.length} places (0 to #{table.length - 1}). Place 0 means see-through. " \
                "Give every pixel a place the list holds."
        end
        return if place.zero? || table[place]

        raise ArgumentError,
              "image :#{name} draws at place #{place}, and its list of colors is see-through at that " \
              "place. Only place 0 means see-through. To fix this, give place #{place} a color, or draw " \
              "those pixels at place 0."
      end

      # ASCII-art form of #image: split the block's art into rows, infer the size
      # from its shape, map each char to a color (or transparency), and pack it.
      def define_ascii_image(name, char_map, colors_name: nil)
        listed = char_map[:colors] # the picture's own list, beside the characters' colours
        rows = yield.to_s.each_line.map(&:chomp).reject(&:empty?)
        raise ArgumentError, "image :#{name} has no art. Add art rows to the block." if rows.empty?

        widths = rows.map(&:length).uniq
        unless widths.size == 1
          raise ArgumentError,
                "image :#{name} has rows of different lengths (#{widths.sort.join(', ')} wide). Every row must be the same length."
        end

        transparent = false
        colors = rows.flat_map do |row|
          row.each_char.map do |ch|
            spec = char_map.fetch(ch) { raise ArgumentError, "image :#{name}: the character '#{ch}' has no color. Give '#{ch}' a color in the map." }
            if spec == :transparent
              transparent = true
              TRANSPARENT_PIXEL
            else
              Graphics::Color.resolve(spec)
            end
          end
        end

        pixels = colors.pack("v*")
        marker = transparent ? TRANSPARENT_PIXEL : nil
        record_picture(Build.bitmap(name, width: widths.first, height: rows.size, pixels: pixels,
                                            transparent: marker,
                                            colors: own_colors(name, listed, pixels, marker), colors_name: colors_name))
        record_visible_bounds(name: name, width: widths.first, height: rows.size, cells: colors, transparent: transparent ? TRANSPARENT_PIXEL : nil)
      end

      # How many colors a picture may be given, and how many of those a pixel may
      # actually be. A picture drawn from its own list has a see-through slot at the
      # front, which the console reads as "leave this pixel alone" whatever color sits
      # there — so it holds one fewer real color than its length.
      #
      # This is the most one picture or `colors` list can name on any console, not what a console
      # shows at once. A console that holds fewer in a list of its own
      # (Console::Description#list_colors) takes the colours each tile uses from the longer list, so
      # a list of five on the Color draws, and each tile is held to the console's list as the art is
      # made, which is where a tile that truly does not fit is refused by name.
      PICTURE_COLORS = 16  # :nodoc:

      # A picture's own table, checked while the author is still looking at the line
      # that wrote it. Three things can be wrong, and each is a plain sentence rather
      # than a number turning up later in a lowering pass:
      # too many colors, a pixel drawn in a color the list does not hold, and a pixel
      # sitting on the see-through slot (where it would vanish).
      def own_colors(name, colors, pixels, transparent)
        return nil if colors.nil?

        table = color_table(name, colors)
        # A list read from the data pack as the game starts holds a marker for each colour
        # (IR::StartFile), so no pixel can be held to it here. The picture's pixels are the
        # game's own colours, and it is drawn in them.
        #
        # Nor is it checked as the game starts, against the colours the file then holds. Nothing in
        # the player's file may stop the game, so a check there could only fall back, and the one
        # fallback is to draw the picture in its own colours, which is what is done anyway: the
        # list is used only to swap the pixels onto another, and that is refused while building
        # (#refuse_swapping_unplaced_pixels!). The all-in-one build of the same game, which the
        # author builds and plays, still holds every pixel to the list.
        return table.map { |value| value || 0x0000 } if table.any? { |color| IR::StartFile.marker?(color) }

        drawn = pixels.unpack("v*").uniq
        drawn.each do |value|
          next if transparent && value == transparent

          # A cartridge's palette keeps a real colour in its see-through slot, and its art can
          # draw that colour from a later place — which is where the pixel is drawn from. Only a
          # colour held at place 0 and nowhere else has nothing to be drawn with.
          slot = table.index.with_index { |entry, place| place.positive? && entry == (value & 0x7FFF) }
          slot ||= table.index(value & 0x7FFF)
          raise ArgumentError, unlisted_color_message(name, value & 0x7FFF) if slot.nil?
          next unless slot.zero?

          raise ArgumentError,
                "image :#{name} draws with #{Graphics::Color.name_for(value & 0x7FFF)}, which is first in its list of " \
                "colors. The first color in the list means see-through, so those pixels will not be drawn. " \
                "Put a see-through entry first and move this color after it."
        end
        table.map { |value| value || 0x0000 }
      end

      # A picture given as colours, in a list read as the game starts, drawn with another list. Such
      # a picture is drawn as it is: its pixels are the game's own colours. Drawn with another
      # list it is swapped by finding each pixel's colour in its own list, and the build does not
      # hold that list's colours (it holds markers, IR::StartFile), so it cannot say which place
      # a pixel is. +poses+ are the pictures +subject+ shows, told other colours. A tile's copy that
      # keeps black as a colour (Tiled#solid_black_image) counts into its own colours, not the list's,
      # so it is held to this as the picture it was made from is.
      def refuse_swapping_unplaced_pixels!(poses, subject)
        picture = poses.map { |pose| solid_black_source(pose) || pose }.find do |pose|
          image = @pictures[pose]
          image && !@painted_colors.key?(pose) && image.places.nil? && image.colors&.any? { |color| IR::StartFile.marker?(color) }
        end
        return unless picture

        raise ArgumentError, "#{subject} was told to draw_with other colors. image :#{picture} gives its pixels as " \
                             "colors, and its colors: list is read from the data pack as the game starts. So the build " \
                             "cannot find the place of each pixel in the list. To fix this, give the pixels as places: " \
                             "`image :#{picture}, ..., colors: ..., places: [...]`. Or build the game all-in-one."
      end

      # A picture's own list, resolved to colors. The see-through entry is kept as nil so
      # nothing mistakes it for the black a real pixel can be drawn in.
      def color_table(name, colors)
        return colors.map { |c| c == :transparent ? nil : list_color(c) } if colors.length <= PICTURE_COLORS

        raise ArgumentError,
              "image :#{name} was given #{colors.length} colors. A picture drawn from its own list of " \
              "colors can have #{PICTURE_COLORS} of them, the first meaning see-through. Give it " \
              "#{PICTURE_COLORS} or fewer, or give it none and the framework works the list out."
      end

      def unlisted_color_message(name, value)
        "image :#{name} draws with #{Graphics::Color.name_for(value)}, which is not in the list of colors it was " \
          "given. A picture given `colors:` is drawn from those colors and no others. Add this one to " \
          "the list, or draw the picture with a color already in it."
      end

      # Remember the box around an image's visible (non-transparent) pixels, so a
      # sprite made from it collides on the art itself, not the empty margin around it.
      # +cells+ is the image's pixels row-major and +transparent+ the value that marks a
      # see-through one (nil if the image is fully opaque — then the box is the whole
      # image). A blank image (nothing but transparent) also falls back to the whole
      # image, so its collision box is never empty.
      def record_visible_bounds(name:, width:, height:, cells:, transparent:)
        return if @reading_picture_aside

        if transparent.nil?
          @image_bounds[name] = [0, 0, width, height]
          return
        end

        min_x = width
        min_y = height
        max_x = -1
        max_y = -1
        height.times do |y|
          width.times do |x|
            next if cells[(y * width) + x] == transparent

            min_x = x if x < min_x
            max_x = x if x > max_x
            min_y = y if y < min_y
            max_y = y if y > max_y
          end
        end

        @image_bounds[name] = max_x.negative? ? [0, 0, width, height] : [min_x, min_y, max_x - min_x + 1, max_y - min_y + 1]
      end

      def positive_dims!(name, width, height)
        return if DSL::Whole.positive?(width) && DSL::Whole.positive?(height)

        raise ArgumentError, "image :#{name} needs a width and height above 0. Got #{width}x#{height}."
      end
    end
  end
end
