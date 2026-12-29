# frozen_string_literal: true

module VBlank
  module IR
    # The auto-managed color palette for indexed bitmap display.
    #
    # Some displays don't store a full color in every pixel. Instead each pixel is
    # a small number — an *index* — that picks a color out of a shared 256-entry
    # table (the palette). It's a memory trick: one byte per pixel instead of two,
    # which is what leaves room for two full screens and makes tear-free
    # double-buffering possible. The catch is a hard ceiling of 256 distinct colors
    # on screen at once.
    #
    # The framework's promise is that a game author never has to know any of that:
    # they keep naming colors (`clear_screen :navy`, `fill_rect ..., :gold`) and the
    # machinery builds the table for them. This pass is what keeps that promise. It
    # walks a finished program, collects every distinct color it actually uses, and
    # assigns each one a table slot. A backend that targets an indexed display then
    # reads two things off it: #entries, the table to upload, and #index_of(color),
    # the number to write for each pixel of a given color.
    #
    # This is pure, target-agnostic analysis — it inspects the IR and produces a
    # color-to-slot mapping, nothing machine-specific. Where that table physically
    # lives, and how a pixel byte gets written, is the backend's concern.
    class Palette
      # Raised when a program uses more distinct colors than the table can hold.
      # A friendly build-time error, not a silent failure.
      class Overflow < VBlank::BuildError; end

      # Raised when a program supplies its own table and then draws with a color that
      # is not in it.
      class Missing < VBlank::BuildError; end

      # Raised when two screens supply different tables. The display has one.
      class Conflict < VBlank::BuildError; end

      # The table has 256 slots. Slot 0 is reserved for black so that an all-zero
      # (freshly cleared, never-painted) screen reads as black for free — the same
      # "empty screen is black" behavior the direct-color display gives you.
      CAPACITY = 256
      BLACK = 0x0000

      # What to do where a lit shape draws a color the screen's `colors:` leave out.
      SHAPE_LIGHT_FIX = "To fix this, give the shape `lit: false`, or use a screen without `colors:`."

      # Build the palette for a program, or raise Palette::Overflow if it names more
      # distinct colors than fit.
      #
      # +scopes+ narrows what's collected to a given set of statement subtrees —
      # the backend passes the buffered scenes only, since the palette exists for
      # the indexed double-buffered screen and a direct-color scene needs no slots.
      # Omitted, it collects the whole program (handy for inspecting a program's
      # colors in isolation).
      def self.build(program, scopes: nil)
        new(program, scopes)
      end

      # Slot for a color the program uses. +spec+ is anything the author could have
      # written — a name, a hex string, a raw value — resolved the same way the draw
      # verbs resolve it, so `:green`, `0x03E0`, and `"#00F800"` all find one slot.
      # Black is always present; any other color the program never used is a caller
      # bug (the pass would have collected a color that's really drawn), so it's a
      # clear error rather than a wrong index.
      def index_of(spec)
        value = Graphics::Color.resolve(spec)
        @slots.fetch(value) do
          raise ArgumentError,
                "color #{spec.inspect} is not in the palette — this program never draws it"
        end
      end

      # Does the table have a slot for +spec+? (#index_of raises for one it does not.)
      def holds_color?(spec) = @slots.key?(Graphics::Color.resolve(spec))

      # The raw 15-bit color at a slot (what a backend uploads for that entry).
      def color_at(index)
        @entries.fetch(index)
      end

      # A picture as palette numbers: one byte a pixel, each the slot its color sits in.
      #
      # The indexed screen holds a number per pixel where every picture in the framework holds
      # a whole color, so nothing can be drawn on that screen until this conversion happens.
      # Returns the bytes and the number that means "leave this pixel alone", which is nil for
      # a picture that has no see-through pixels.
      def indices_for(bitmap)
        clear = bitmap.transparent
        marker = clear && transparent_index(bitmap)

        numbers = bitmap.shading && bitmap.places_in_shading(bitmap.shading)
        bytes = bitmap.pixels.unpack("v*").each_with_index.map do |value, at|
          next marker if clear && value == clear
          next slot_for_place(bitmap.shading, numbers[at]) if numbers && @place_slots.key?([bitmap.shading, numbers[at]])

          @slots.fetch(value & 0x7FFF) { raise Missing, unplaceable_message(bitmap, value) }
        end

        [bytes.pack("C*"), marker]
      end

      # Two places of one colour that darken apart. A shading finds a pixel's darkening by its
      # number on this screen, and two places of a shading that hold one colour have one number
      # unless something gives them two. A picture given as numbers into the shading's colours
      # (Nodes::Bitmap#places_in_shading) gives which place each pixel is, so every place that
      # holds the colour of an earlier place and darkens differently gets a number of its own,
      # holding the same colour. Its own palette puts it after every other colour, so a game
      # without such a picture keeps its numbers; a palette the game gives must hold the colour
      # once more for it (#claim_given_slots!).
      #
      # The number a place of shading +shading_name+ is drawn with.
      def slot_for_place(shading_name, place) = @place_slots.fetch([shading_name, place])

      # The place of shading +shading_name+ the number +slot+ was given to, or nil for a number
      # that is its colour's (the shading finds that one's place by its colour).
      def place_at_slot(shading_name, slot)
        owner, place = @slot_places[slot]
        place if owner == shading_name
      end

      # Can #indices_for be asked about +bitmap+: does it draw on a painted screen, or hold only
      # colors the table has? A picture that is only ever a tile, of a color no tear-free screen
      # shows, has nothing to do with this table, and asking would refuse a color nobody put here.
      def covers?(bitmap)
        @drawn_pictures ||= @roots.flat_map { |root| pictures_drawn_in(root) }
        return true if @drawn_pictures.include?(bitmap.name)

        clear = bitmap.transparent
        bitmap.pixels.unpack("v*").all? { |value| (clear && value == clear) || @slots.key?(value & 0x7FFF) }
      end

      # A see-through pixel needs a number that is not any slot, since every slot is a real
      # color a drawer would paint. The first number past the end of the table is that, and it
      # exists only while the table has room — a full one leaves nothing to mark it with.
      def transparent_index(bitmap)
        return @entries.size if @entries.size < CAPACITY

        raise Missing,
              "The picture :#{bitmap.name} has see-through pixels, but the screen's #{CAPACITY} " \
              "colors are all in use, so there is no number left to mean \"leave this pixel " \
              "alone\". Free one color, or draw this picture with no see-through pixels."
      end

      # The table to upload, slot by slot: entries[i] is the 15-bit color at slot i.
      # entries[0] is always black.
      def entries
        @entries.dup
      end

      # How many slots are in use (>= 1, since black always occupies slot 0).
      def size
        @entries.size
      end

      private

      def initialize(program, scopes)
        roots = scopes || [program] # the subtrees to gather colors from
        @program = program
        @roots = roots
        @place_slots = {} # [shading name, place] => the number that place is drawn with (#slot_for_place)
        @slot_places = {} # that number => [shading name, place]
        @slots_by_darkening = {} # PlaceDarkenedApart#slot_key => its number, shared by places that darken alike
        apart = places_darkened_apart(roots)
        given = given_entries(program)
        return use_given_palette!(given, roots, apart) if given

        distinct = colors_drawn_in(roots).uniq # first-seen order, deduped by resolved value
        extra = apart.map(&:slot_key).uniq.size
        needed = (distinct + [BLACK]).uniq.size + extra # one slot per color, plus reserved black
        raise Overflow, overflow_message(distinct.size + extra, from_light: colors_only_light_draws(roots, distinct)) if needed > CAPACITY

        # value(15-bit) => slot. Black goes in first so it lands at 0; the rest take
        # slots in first-seen order.
        @slots = { BLACK => 0 }
        distinct.each { |value| @slots[value] ||= @slots.size }
        @entries = @slots.keys # keys are inserted in slot order, so this is the table
        apart.each { |place| assign_place_slot(place) { @entries.size.tap { @entries << place.color } } }
      end

      # A place of a lit picture of numbers that holds the colour of an earlier place of its
      # shading and darkens another way: the shading's name, the place, its colour, and its colour
      # at each level. Places of one shading and colour that darken alike share a number, found
      # by #slot_key.
      PlaceDarkenedApart = Data.define(:shading, :place, :color, :darkening) do
        def slot_key = [shading, color, darkening]
      end

      # Every PlaceDarkenedApart the lit fills under +roots+ draw, in the order their pictures name them.
      def places_darkened_apart(roots)
        lit = roots.flat_map { |root| root.walk.select { |node| node.kind == :fill_face && node.shading } }
        return [] if lit.empty?

        shadings, bitmaps = shadings_and_bitmaps
        lit.flat_map do |fill|
          shading = shadings[fill.shading]
          next [] unless shading

          darkening = ->(place) { shading.levels.map { |level| shading.colors[level[place]] } }
          fill.pictures.filter_map { |name| bitmaps[name]&.places_in_shading(fill.shading) }.flatten.uniq.filter_map do |place|
            color = shading.colors[place]
            place_darkening = darkening.call(place)
            next if place_darkening == darkening.call(shading.places[color])

            PlaceDarkenedApart.new(shading: fill.shading, place: place, color: color, darkening: place_darkening)
          end
        end.uniq
      end

      # The program's shadings and pictures by name, the program walked once.
      def shadings_and_bitmaps
        shadings = {}
        bitmaps = {}
        @program.walk do |node|
          shadings[node.name] = node if node.kind == :shading
          bitmaps[node.name] = node if node.kind == :bitmap
        end
        [shadings, bitmaps]
      end

      # Gives +place+ a number: the one an earlier place that darkens alike has, or the block's.
      def assign_place_slot(place)
        slot = (@slots_by_darkening[place.slot_key] ||= yield)
        @place_slots[[place.shading, place.place]] = slot
        @slot_places[slot] ||= [place.shading, place.place]
      end

      # A table the program brought with it, because its pictures were made against that
      # table and their pixels are numbers picking out of it. Slots are its order, not
      # ours, so nothing may be reordered and nothing may be added — including black,
      # which the derived path reserves at slot 0 and this path leaves entirely to the
      # program (an unpainted screen reads as whatever the program put first).
      #
      # A duplicate color keeps its first slot for drawing, and both slots stay in the
      # table: a real imported palette repeats colors, and dropping the later one would
      # shift every slot after it and break every picture.
      def use_given_palette!(given, roots, apart)
        @entries = given
        @slots = {}
        given.each_with_index { |value, slot| @slots[value] ||= slot }

        missing = colors_drawn_in(roots).uniq.reject { |value| @slots.key?(value) }
        raise Missing, missing_message(missing, roots) unless missing.empty?

        claim_given_slots!(apart)
      end

      # A place that darkens apart from an earlier place of its colour takes a later slot of the
      # given table that holds the colour and nothing has taken: the slot of its own number where
      # that holds it (a game whose table and shading are one list), else the first such slot.
      def claim_given_slots!(apart)
        taken = @slots.values
        apart.each do |place|
          assign_place_slot(place) do
            free = (0...@entries.size).select { |slot| @entries[slot] == place.color && !taken.include?(slot) }
            slot = free.include?(place.place) ? place.place : free.first
            raise Missing, place_without_slot_message(place) unless slot

            taken << slot
            slot
          end
        end
      end

      def place_without_slot_message(place)
        color = name_for(place.color)
        "Shading :#{place.shading} has #{color} at place #{place.place} and at an earlier place, and the " \
          "two places darken to different colors. A lit picture draws place #{place.place}. The screen's " \
          "`colors:` does not hold #{color} once more for it, so the screen cannot keep the two places " \
          "apart. Add #{color} to the screen's `colors:` again."
      end

      # Which picture a color came from, where one did. An unexpected color usually arrives in a
      # picture rather than in something somebody typed, so saying which picture is most of the
      # help — without it the author is hunting a number through their own art.
      def picture_holding(value, roots)
        roots.each do |root|
          root.walk do |node|
            next unless node.kind == :bitmap

            pixels = node.pixels.unpack("v*")
            return node.name if pixels.any? { |p| p != node.transparent && (p & 0x7FFF) == value }
          end
        end
        nil
      end

      # A screen may name which colors it shows. Several scenes may each name a screen,
      # but the display has one table, so two different ones is a contradiction rather
      # than a choice.
      def given_entries(program)
        tables = program.walk.filter_map { |node| node.kind == :screen ? node.colors : nil }.uniq
        raise Conflict, conflict_message(tables) if tables.length > 1

        tables.first
      end

      # Every distinct color the given subtrees draw, in first-seen order. Two
      # sources: the draw verbs (which carry an unresolved color spec) and bitmap
      # definitions (whose pixels are already packed 15-bit values). Walks each
      # subtree whole, not just its statement children, so a color used only in an
      # else-branch (held in an attr, not a child) still gets a slot.
      #
      # A picture declared outside those subtrees counts where one of them draws it. Its colors
      # come after the rest, so a program whose pictures are all inside keeps its slots.
      def colors_drawn_in(roots)
        values = []
        roots.each do |root|
          root.walk do |node|
            if node.kind == :bitmap
              collect_bitmap(node, values)
            else
              node.drawn_colors.each { |color| values << Graphics::Color.resolve(color) }
            end
          end
        end
        drawn = roots.flat_map { |root| pictures_drawn_in(root) }
        @program.walk { |node| collect_bitmap(node, values) if node.kind == :bitmap && drawn.include?(node.name) }
        lit = roots.flat_map { |root| root.walk.select { |node| node.kind == :fill_face && node.shading } }
        values.concat(shaded_colors(lit)) unless lit.empty?
        values
      end

      # Every colour the lit fills +fills+ can draw beside their pictures' own: each of those
      # colours at every level of its fill's shading (Nodes::Shading). The program is walked once
      # for all of them.
      #
      # A picture given as numbers into the fill's shading (Nodes::Bitmap#places_in_shading) is
      # darkened by its numbers, so those are what it reaches; any other by its colours.
      def shaded_colors(fills)
        shadings, bitmaps = shadings_and_bitmaps
        fills.flat_map do |fill|
          shading = shadings[fill.shading]
          next [] unless shading

          places = shading.places
          fill.pictures.filter_map { |name| bitmaps[name] }.flat_map do |bitmap|
            numbers = bitmap.places_in_shading(fill.shading)
            next numbers if numbers

            bitmap.pixels.unpack("v*").reject { |pixel| pixel == bitmap.transparent }
                  .filter_map { |pixel| places[pixel & 0x7FFF] }
          end.uniq.flat_map { |place| shading.levels.map { |level| shading.colors[level[place]] } }
        end
      end

      # The pictures +root+ draws by name, on a screen that paints them.
      def pictures_drawn_in(root)
        names = []
        root.walk do |node|
          case node.kind
          when :blit, :draw_column_at then names << node.name
          when :background then names.concat(node.tiles) # stamped tile by tile
          when :fill_face then names.concat(node.pictures)
          when :blit_pose, :object then names.concat(node.poses)
          end
        end
        names.uniq
      end

      # How many of +distinct+ are on the screen only because of the light of a shape: colors its
      # pictures hold and nothing else +roots+ draw does.
      def colors_only_light_draws(roots, distinct)
        lit, others = roots.flat_map { |root| root.walk.to_a }.partition do |node|
          node.kind == :bitmap && lit_shape_picture?(node.name)
        end
        from_light = []
        lit.each { |node| collect_bitmap(node, from_light) }
        return 0 if from_light.empty?

        elsewhere = []
        others.each do |node|
          next collect_bitmap(node, elsewhere) if node.kind == :bitmap

          node.drawn_colors.each { |color| elsewhere << Graphics::Color.resolve(color) }
        end
        (distinct & (from_light - elsewhere - [BLACK])).size
      end

      # A bitmap's pixels are already resolved BGR555 halfwords. Its transparent
      # pixels mean "don't draw" rather than a color, so they don't need a slot —
      # skip them before masking (the transparent marker sets a bit a real color
      # never has, so masking it would turn it into a real color).
      def collect_bitmap(node, values)
        transparent = node.transparent
        node.pixels.unpack("v*").each do |value|
          next if transparent && value == transparent

          values << (value & 0x7FFF)
        end
      end

      # A picture is where an unexpected color usually comes from, because nobody typed it —
      # so say which picture, not just which color.
      def unplaceable_message(bitmap, value)
        if lit_shape_picture?(bitmap.name)
          return "The light of a shape made the color #{name_for(value & 0x7FFF)}, which the screen does not " \
                 "show. A screen given `colors:` shows those colors and no others. #{SHAPE_LIGHT_FIX}"
        end
        if color_face_picture?(bitmap.name)
          color = name_for(value & 0x7FFF)
          return "A face of a place has the color #{color}, which the screen does not show. A screen given " \
                 "`colors:` shows those colors and no others. To fix this, add #{color} to that list, or give the " \
                 "face a color that is in it."
        end

        "The picture :#{bitmap.name} holds the color #{name_for(value & 0x7FFF)}, which the " \
          "screen does not show. A screen given `colors:` shows those colors and no others, so " \
          "either add this one to that list or use a picture drawn from the colors already in it."
      end

      def missing_message(missing, roots)
        named = missing.first(6).map { |value| describe_color(value, roots) }.join(", ")
        more = missing.length > 6 ? ", and #{missing.length - 6} more" : ""
        one = missing.length == 1
        "This program draws with #{one ? 'a color' : "#{missing.length} colors"} the screen was " \
          "not given: #{named}#{more}. A screen given `colors:` shows those colors and no others. " \
          "#{missing_fix(missing, roots)}"
      end

      # The one way out of +missing+ colors, which a lit shape changes: its light makes colors
      # the game did not write.
      def missing_fix(missing, roots)
        from_light = missing.count { |value| lit_shape_picture?(picture_holding(value, roots)) }
        if from_light.zero?
          "Add #{missing.length == 1 ? 'it' : 'them'} to that list, or draw with a color that is already in it."
        elsif from_light == missing.length
          SHAPE_LIGHT_FIX
        else
          "To fix this, use a screen without `colors:`, or give the shape `lit: false` and add the other colors."
        end
      end

      def describe_color(value, roots)
        picture = picture_holding(value, roots)
        return name_for(value) unless picture
        return "#{name_for(value)} (made by the light of a shape)" if lit_shape_picture?(picture)
        return "#{name_for(value)} (on a face of a place)" if color_face_picture?(picture)

        "#{name_for(value)} (in the picture :#{picture})"
      end

      # Is +name+ the picture of a face in one color, which the game never named?
      def color_face_picture?(name) = Messages::MadeNames.read(name)&.first == :color_face

      # Is +name+ the picture of a color the light of a shape made, darker than the one given?
      def lit_shape_picture?(name) = Messages::MadeNames.read(name)&.first == :lit_shape_color

      # Say :magenta rather than #7C1F where the color has a name people write.
      def name_for(value) = Graphics::Color.name_for(value)

      def conflict_message(tables)
        "Two screens were given different colors (#{tables.map(&:length).join(' and ')} of them). " \
          "The display holds one table of colors at a time, so every screen must be given the same " \
          "list. Give one list to all of them."
      end

      def overflow_message(count, from_light: 0)
        return light_overflow_message(count, from_light) if from_light.positive?

        "This program uses #{count} distinct colors, but the double-buffered display " \
          "shows at most #{CAPACITY} at once (one slot is reserved for a black background, " \
          "leaving #{CAPACITY - 1} for your colors). Reuse colors where you can, or switch to " \
          "the single-buffered screen with `screen :bitmap` (which allows thousands of colors)."
      end

      # A place needs the screen that does not tear, so the other screen is no way out here.
      def light_overflow_message(count, from_light)
        words = "This program uses #{count} distinct colors. A screen that does not tear shows at most " \
                "#{CAPACITY - 1} of them, and a black background. The light on shapes, which `sunlight` sets, " \
                "makes #{from_light} of them. It gives each side a color by the way the side faces. To fix " \
                "this, give shapes `lit: false`, or use fewer colors."
        return words unless draws_turned_lit_shapes?

        "#{words} A shape turned with `facing:` needs a color for each darker step. `lit: false` on a " \
          "`draw_place` line with `facing:` takes away only those."
      end

      # Does a line draw a lit copy of a place whose shapes turn (DSL::RelitPlace)?
      def draws_turned_lit_shapes?
        @program.walk.any? do |node|
          node.kind == :draw_place && node.place.to_s != Messages::MadeNames.written_place(node.place)
        end
      end
    end
  end
end
