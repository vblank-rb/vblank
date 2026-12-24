# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        class Lowering
          # A painted screen, lowered for a Super Nintendo: each drawing statement a call into
          # Runtime::Paint, and what it paints — its colours, its pictures, its text — made into
          # SNES::PaintedArt while the program is built. Mixed into Lowering.
          #
          # Text and digits are pictures too: the words of a `draw_text` are known when the game is
          # built, so they are drawn once, here, in their font and colour, and painted at run time as
          # any picture is. A digit is one of ten such pictures, picked by the number; text in a
          # colour picked as the game runs is one of two.
          module Paint
            STATEMENT_KINDS = %i[
              clear_screen fill_rect draw_rect_at pixel inside blit blit_pose draw_text
              draw_digit save_region restore_region camera draw_column_at
            ].freeze

            def emit_paint_statement(node)
              case node.kind
              when :clear_screen then emit_clear_screen(node)
              when :fill_rect then emit_fill_rect(node)
              when :draw_rect_at then emit_fill_rect(node)
              when :pixel then emit_pixel(node)
              when :inside then emit_inside(node)
              when :blit then emit_blit(node)
              when :blit_pose then emit_blit_pose(node)
              when :draw_text then emit_draw_text(node)
              when :draw_digit then emit_draw_digit(node)
              when :save_region then emit_save_region(node)
              when :restore_region then emit_restore_region(node)
              when :camera then emit_camera(node)
              when :draw_column_at then emit_draw_column_at(node)
              else raise LoweringError, "no writer here for #{node.kind.inspect}"
              end
            end

            # What a column of a picture is handed over in (#emit_draw_column_at), the height first.
            COLUMN = %i[height slice x top width].freeze

            # What a picture's column holds for a pixel that is see-through (Runtime::Paint).
            SEE_THROUGH = 0xFF

            # The kinds that paint, which make a screen painted when the game names none. The camera
            # only moves the view over what was painted.
            PAINTING = (STATEMENT_KINDS - [:camera]).freeze

            # Whether +program+'s screen is painted: it names `screen :bitmap`, or it names no screen and
            # paints. A program can have only one kind (see #refuse_unmade_picture!).
            def self.painted?(program)
              modes = program.walk.select { |node| node.kind == :screen }.map(&:mode).uniq
              return modes.include?(:bitmap) unless modes.empty?

              program.walk.any? { |node| PAINTING.include?(node.kind) }
            end

            # Whether +program+'s painted screen shows its pixels bigger (`screen :bitmap, pixel_size:
            # 2`), on Mode 7 (Runtime::PaintDoubled). Such a screen has one layer and keeps its
            # pictures a byte a pixel, so it has no text layer, no second picture and no inks.
            def self.doubled?(program) = painted?(program) && !program.pixel_size.nil? && program.pixel_size > 1

            # The SNES::PaintedArt the game paints with.
            attr_reader :painted_art

            def prepare_paint
              @painted = Paint.painted?(@program)
              @doubled = Paint.doubled?(@program)
              @painted_art = PaintedArt.new
              @picture_lists = [] # each a list of SNES::PaintedArt pictures' numbers
              @patches = {} # a backing buffer's name -> [its place, its width, its height]
              @column_routines = {} # a picture's name -> the routine that draws a column of it
              @column_tables = {} # a picture's name -> its columns' places
              @column_flags = {} # a table of columns' starts -> the byte after each start
              @doubled_column_pictures = {} # a picture drawn a column at a time on big pixels -> true (a Hash: LoweringState copies no Set)
              @inks = [] # each a TextInk, by its number
              @text_inks = {} # a draw_text node's object_id -> its ink's number, or nil for none
              # The text layer's tiles and texts, when the runtime keeps one (Runtime::TextLayer).
              @text_layer_art = (TextLayerArt.new if Runtime::TextLayer.kept?(@memory))
            end

            # Whether +program+'s painted screen shows text on a layer of its own (Runtime::TextLayer):
            # it writes text that can go there, and never moves the camera, whose room in video RAM
            # the layer takes, and shows no sprite over the picture, whose tiles take the room the
            # layer's tiles would.
            def self.text_layer?(program)
              painted?(program) && !doubled?(program) && program.walk.none? { |node| node.kind == :camera } &&
                !sprites_over_picture?(program) &&
                program.walk.any? { |node| node.kind == :draw_text && layer_pixels(node) }
            end

            # Whether +program+ shows sprites over its painted screen of small pixels
            # (Runtime::Paint, "sprites over the picture"). Big pixels refuse such a sprite on every
            # console (Guardrails::Checks::BiggerPixelsNotMadeYet).
            def self.sprites_over_picture?(program)
              painted?(program) && !doubled?(program) && IR::SpritesOverPicture.any?(program)
            end

            # Whether +program+'s painted screen can take turns between two pictures
            # (Runtime::PaintTurns). Keeping the other picture costs a game the room of a second map
            # and half its log, so a pass of more paintings than the half holds is painted partway
            # and can no longer be passed over as the same as the last. That is only worth paying
            # for a screen that can paint something other than it did on the pass before:
            #
            # - it clears the whole screen again as it runs (a clear outside the program's setting
            #   up), since only a pass that clears is compared with a picture shown before; and
            # - a painting can come out differently from one pass to the next: one under a test, a
            #   repeat, a routine or a scene (which may be called on some passes and not others), or
            #   one whose numbers or colour are worked out as the game runs.
            #
            # A screen that paints the same paintings at the same places on every pass matches the
            # last pass whole and never needs the other picture, and one that never clears again
            # never compares a pass with one; either keeps the whole log.
            def self.takes_turns?(program)
              return false if doubled?(program)

              paintings = program.walk.select { |node| PAINTING.include?(node.kind) }
              paintings.any? { |node| node.kind == :clear_screen && node.parent&.kind != :program } &&
                paintings.any? { |node| !painted_alike_each_pass?(node) }
            end

            # The statements a painting can sit inside and still be painted the same way each time the
            # game's loop comes round: the program, the loop itself, and an area (whose edges are
            # known when the game is built).
            ALIKE_EACH_PASS_INSIDE = %i[program loop inside].freeze

            # Whether +node+, a painting, is painted the same on every pass that reaches it: every
            # number it is given known now, its colour not picked as the game runs, and nothing around
            # it that can skip it or repeat it.
            def self.painted_alike_each_pass?(node)
              return false if node.respond_to?(:picked) && node.picked
              return false unless node.walk.all? { |part| part.equal?(node) || part.kind == :int }

              around = node.parent
              while around
                return false unless ALIKE_EACH_PASS_INSIDE.include?(around.kind)

                around = around.parent
              end
              true
            end

            # The screen's pixels a `draw_text` writes, when it can go on the text layer: in one colour,
            # at a place known now, all of it on the screen. nil for any other.
            def self.layer_pixels(node)
              return nil if node.picked

              x = constant_of(node.x)
              y = constant_of(node.y)
              return nil unless x && y

              TextLayerArt.pixels_at(node.text, node.fonts.get(node.font), x, y)
            end

            # The places across modulo eight, 0 to 7, a picture painted at +x+ can be painted at: the
            # runs of its rows SNES::PaintedArt must keep. A number written in the game is one place.
            # A sum, difference or product, or the bits of two numbers, is worked out from its two
            # sides' places, since a number's lowest three bits follow from theirs alone; so
            # `column * 8` is place 0 and `column * 8 + 3` place 3, wherever the column is. A shift
            # left by a written count is a product. Anything else, a variable most of all, can be
            # at any of the eight.
            def self.shifts_reachable(x) = shifts_of(x).to_a.sort

            ALL_SHIFTS = (0...PaintedArt::SHIFTS).to_a.freeze
            # The operators whose lowest three bits are those of the same operator on the two sides'.
            LOW_BITS_KEPT = %i[+ - * & | ^].freeze

            # +left+ +operator+ +right+, for one of LOW_BITS_KEPT.
            def self.low_bits_of(operator, left, right)
              case operator
              when :+ then left + right
              when :- then left - right
              when :* then left * right
              when :& then left & right
              when :| then left | right
              when :^ then left ^ right
              end
            end

            def self.shifts_of(operand)
              constant = constant_of(operand)
              return [constant & 7] if constant
              return ALL_SHIFTS unless operand.is_a?(IR::Node)

              case operand.kind
              when :neg then shifts_of(operand.operand).map { |shift| -shift & 7 }.uniq
              when :bit_not then shifts_of(operand.operand).map { |shift| ~shift & 7 }.uniq
              when :binop then binop_shifts(operand)
              else ALL_SHIFTS
              end
            end

            def self.binop_shifts(node)
              left = shifts_of(node.lhs)
              if node.op == :<<
                count = constant_of(node.rhs)
                return ALL_SHIFTS unless count
                return [0] unless count.between?(0, 31)

                return left.map { |shift| (shift << count) & 7 }.uniq
              end
              return ALL_SHIFTS unless LOW_BITS_KEPT.include?(node.op)

              left.product(shifts_of(node.rhs)).map { |a, b| low_bits_of(node.op, a, b) & 7 }.uniq
            end

            # +operand+'s number when it is one known now.
            def self.constant_of(operand)
              return operand if operand.is_a?(Integer)

              operand.value if operand.is_a?(IR::Node) && operand.kind == :int
            end

            # Whether +program+ paints text in a colour picked as it runs, which an ink can paint
            # (#emit_draw_text): its colours then change as it runs (Runtime::Tint::COLORS_NOW).
            def self.inks?(program)
              painted?(program) && !doubled?(program) && program.walk.any? { |node| node.kind == :draw_text && node.picked }
            end

            def painted? = @painted

            def doubled? = @doubled

            # The sprites' colours on a painted screen: the second half of the colour memory, where
            # Art put each set of colours a sprite over the picture uses, kept from the painting
            # (PaintedArt#keep_places), once those sets are all made and before anything is painted.
            def keep_sprite_colors_from_painting
              return unless @painted && Paint.sprites_over_picture?(@program)

              sprites_at = Art::PALETTES * Art::PLACES
              _, count = @art.colors_shown.find { |first, _| first == sprites_at }
              return unless count

              @painted_art.keep_places(sprites_at, @art.cgram.unpack("v*")[sprites_at, count])
            end

            # The painted picture's rows: the small picture's with big pixels.
            def painted_height = @doubled ? Runtime::PaintDoubled::HEIGHT : Runtime::Picture::SCREEN_HEIGHT

            # Does the game draw columns of pictures on the console (Runtime::Paint's
            # rt_paint_column)? Columns drawn in a routine on the Super FX chip are the chip's own
            # (Runtime::ChipColumns).
            def paints_columns?
              return false unless @painted

              on_chip = @chip_routines.flat_map { |name| Reach.statements_under(@funcs.fetch(name)) }.to_h { |node| [node.object_id, true] }
              @reachable.any? { |node| node.kind == :draw_column_at && !on_chip[node.object_id] }
            end

            # The numbers a column is handed over in, kept before any routine is made, since a routine
            # can be lowered more than once. A screen of big pixels keeps none: they go straight to
            # the runtime's own place for them (#emit_doubled_column).
            def keep_column_numbers
              return unless paints_columns? && !@doubled

              @column_numbers = COLUMN.to_h { |what| [what, keep_local(:"column_#{what}")] }
            end

            # The code that draws columns on a screen of big pixels, as the cartridge counts it.
            COLUMN_CODE = W65816::Holding.new(what: "the code that draws the game's pictures a column at a time",
                                              fix: "draw columns of pictures of fewer different heights")

            # The routine that draws a column of each picture drawn so on the console, and the table of
            # its columns for each picture drawn so on the console or the Super FX chip. The chip's
            # tables are their own: a see-through pixel is place 0 there, and black another place
            # (PaintedArt#place_never_nought). On a screen of big pixels a column's start is followed
            # by a byte that is 1 for a column with see-through pixels (Runtime::PaintDoubled).
            def column_sections
              @column_routines.each_key do |name|
                image = @cache.image(picture_named(name))
                @column_tables[column_starts_label(name)] = Array.new(image.width) { |slice| column_places(image, slice) }
              end
              @doubled_column_pictures.each_key do |name|
                image = @cache.image(picture_named(name))
                columns = Array.new(image.width) { |slice| column_places(image, slice) }
                @column_tables[column_starts_label(name)] = columns
                @column_flags[column_starts_label(name)] = columns.map { |places| places.include?(SEE_THROUGH) ? 1 : 0 }
              end
              chip_column_pictures.each do |name|
                image = @cache.image(picture_named(name))
                @column_tables[chip_column_starts(name)] = Array.new(image.width) { |slice| chip_column_places(image, slice) }
              end
              @column_routines.map do |name, label|
                image = @cache.image(picture_named(name))
                routine_section(label, [], routine: "#{name.inspect} drawn a column at a time") { emit_column_walk(name, image) }
              end
            end

            # Every backing buffer — the patch of the screen under a sprite on a painted screen — given
            # its room in work RAM.
            def reserve_patches
              @program.walk.select { |node| node.kind == :backing_buffer }.each do |node|
                bytes = (@doubled ? Runtime::PaintDoubled : Runtime::Paint).patch_bytes(node.width, node.height)
                place = @memory.reserve_far("the patch under #{node.name.inspect}", bytes)
                @patches[node.name] = [place, node.width, node.height]
              end
            end

            # The tables Runtime::Paint reads, as sections for the Linker: the colours, every picture
            # and its rows, and the lists of pictures.
            def paint_sections
              return doubled_paint_sections if @doubled

              tables = W65816.new("paint tables", holds: Picture::ART)
              tables.label("art colors")
              tables.data_bytes(@painted_art.cgram.bytes)
              tables.label("paint pictures")
              @painted_art.pictures.each do |picture|
                tables.data_longs("paint rows #{picture.number}")
                tables.data_bytes(0)
                tables.data_words(picture.across, picture.height)
              end
              # Each picture's eight words: where in a row the run for each place across modulo
              # eight starts (PaintedArt#run_starts).
              tables.label("paint picture runs")
              @painted_art.pictures.each { |picture| tables.data_words(*@painted_art.run_starts(picture)) }
              tables.label("paint picture lists")
              @picture_lists.each_index do |number|
                tables.data_longs("paint picture list #{number}")
                tables.data_bytes(0)
              end
              @picture_lists.each_with_index do |numbers, number|
                tables.label("paint picture list #{number}")
                tables.data_words(numbers.length, *numbers)
              end
              # Each ink: its place's byte in the colour list, the colour shown and the colour picked.
              tables.label("paint inks")
              @inks.each { |ink| tables.data_words(ink.ink.place * 2, ink.shown, ink.picked, 0) }
              tables.data_words(0) if @inks.empty?
              @text_layer_art&.emit_tables(tables)
              @painted_art.pictures.each do |picture|
                tables.label("paint rows #{picture.number}")
                picture.height.times do |row|
                  tables.data_longs("paint row #{picture.number}.#{row}")
                  tables.data_bytes(0)
                end
              end
              [tables.section, *picture_row_sections, *column_table_sections]
            end

            # The most bytes of pictures' rows in one section: well inside a bank of the cartridge.
            ROWS_A_SECTION = 0x6000

            # The same tables for a screen of big pixels (Runtime::PaintDoubled): the colours, each
            # picture's place, width and height, the lists of pictures, and each picture's rows as
            # runs of a byte a pixel.
            def doubled_paint_sections
              tables = W65816.new("paint tables", holds: Picture::ART)
              tables.label("art colors")
              tables.data_bytes(@painted_art.cgram.bytes)
              tables.label("paint pictures")
              @painted_art.pictures.each do |picture|
                tables.data_longs("paint runs #{picture.number}")
                tables.data_bytes(0)
                tables.data_words(picture.width, picture.height)
              end
              tables.label("paint picture lists")
              @picture_lists.each_index do |number|
                tables.data_longs("paint picture list #{number}")
                tables.data_bytes(0)
              end
              @picture_lists.each_with_index do |numbers, number|
                tables.label("paint picture list #{number}")
                tables.data_words(numbers.length, *numbers)
              end
              [tables.section, *doubled_picture_sections, *column_table_sections, *doubled_column_sections]
            end

            # Each picture's runs (Runtime::PaintDoubled's rt_paint_blit), as many pictures to a
            # section as fit; a picture is never split, so its runs are read without crossing a bank.
            def doubled_picture_sections
              sections = []
              asm = nil
              bytes = 0
              @painted_art.pictures.each do |picture|
                runs = Paint.doubled_runs(picture)
                if asm.nil? || bytes + runs.bytesize > ROWS_A_SECTION
                  sections << asm.section if asm
                  asm = W65816.new("paint runs #{sections.length}", holds: Picture::ART)
                  bytes = 0
                end
                asm.label("paint runs #{picture.number}")
                asm.data_bytes(runs.bytes)
                bytes += runs.bytesize
              end
              sections << asm.section if asm
              sections
            end

            # +picture+'s rows as Runtime::PaintDoubled reads them: each row its runs of pixels drawn,
            # a word of how many, a word of how far from the left edge, then a byte for each pixel, its
            # colour's place; and a word of nought after a row's last run.
            def self.doubled_runs(picture)
              Array.new(picture.height) do |y|
                drawn = ->(x) { picture.places.key?([x, y]) }
                runs = (0...picture.width).slice_when { |x, after| drawn.call(x) != drawn.call(after) }
                runs.select { |xs| drawn.call(xs.first) }.map do |xs|
                  [xs.length, xs.first].pack("v2") + xs.map { |x| picture.places.fetch([x, y]) }.pack("C*")
                end.join + [0].pack("v")
              end.join
            end

            private

            # Each picture's columns, top to bottom, a place to a byte, as many to a section as fit, so
            # a wall of many pictures side by side can be bigger than a bank. Where each column
            # starts is a table of its own, in the part that does not move; on a screen of big
            # pixels it is in the picture's record (#doubled_column_sections).
            def column_table_sections
              @column_tables.flat_map do |label, columns|
                bytes = columns.each_slice(ROWS_A_SECTION / columns.first.length).with_index.map do |part, number|
                  column_bytes_section(label, part, number * (ROWS_A_SECTION / columns.first.length))
                end
                next bytes if @column_flags.key?(label)

                starts = W65816.new(label, holds: Picture::ART)
                starts.label(label)
                columns.each_index do |slice|
                  starts.data_longs("#{label}, column #{slice}")
                  starts.data_bytes(0)
                end
                [starts.section, *bytes]
              end
            end

            def column_bytes_section(label, columns, first)
              asm = W65816.new("#{label}, columns from #{first}", holds: Picture::ART)
              columns.each_with_index do |places, number|
                asm.label("#{label}, column #{first + number}")
                asm.data_bytes(places)
              end
              asm.section
            end

            def column_places(image, slice)
              Array.new(image.height) do |row|
                at = (row * image.width) + slice
                image.drawn_at?(at) ? @painted_art.place_of(image.color_at(at)) : SEE_THROUGH
              end
            end

            def chip_column_places(image, slice)
              Array.new(image.height) do |row|
                at = (row * image.width) + slice
                image.drawn_at?(at) ? @painted_art.place_never_nought(image.color_at(at)) : 0
              end
            end

            # Reference#exec_draw_column_at: one column of a picture stretched to a height worked out
            # as the game runs. A height of nought or less draws nothing, and the others are not
            # worked out. The picture's own routine works out where the walk starts, once a
            # column (#emit_column_walk), and the runtime walks it.
            def emit_draw_column_at(node)
              return emit_doubled_column(node) if @doubled

              label = @column_routines[node.name] ||= "column of #{node.name}"
              value(node.height)
              store(@column_numbers.fetch(:height))
              done = fresh("no_height")
              jump_unless(Build.binop(:>, Build.var_ref(@column_numbers.fetch(:height)), Build.int(0)), done)
              [[node.slice, :slice], [node.x, :x], [node.top, :top]].each do |part, what|
                value(value_node(part))
                store(@column_numbers.fetch(what))
              end
              load_constant(node.width || 1)
              store(@column_numbers.fetch(:width))
              call_routine(label)
              @asm.label(done)
            end

            # Only the rows on the screen are walked, so a wall nose-to-nose costs what any wall of the
            # screen's height costs. The step down the picture in 65536ths is worked out here, and
            # where it stands at the first row shown.
            def emit_column_walk(name, image)
              height, x, top, width = %i[height x top width].map { |what| Build.var_ref(@column_numbers.fetch(what)) }
              step, first, last, start = %i[step first last start].map { |what| keep_local(what) }
              value(Build.binop(:/, Build.int(image.height << Reference::FIXED), height))
              store(step)
              pointer = keep_local(:pointer)
              value(Build.clamped(Build.var_ref(@column_numbers.fetch(:slice)), Build.int(0), Build.int(image.width - 1)))
              2.times { @asm.asl(@asm.direct(R0)) } # four bytes to a column's start
              @asm.ldx(@asm.direct(R0))
              2.times do |half|
                @asm.lda(@asm.long_x(column_starts_label(name), half * 2))
                @asm.sta(at_place(place_of(pointer) + (half * 2)))
              end
              value(Build.clamped(Build.neg(top), Build.int(0), Build.int(Int32::MAX)))
              store(first)
              value(Build.clamped(height, Build.int(Int32::MIN), Build.binop(:-, Build.int(painted_height), top)))
              store(last)
              done = fresh("no_rows")
              jump_unless(Build.binop(:<, Build.var_ref(first), Build.var_ref(last)), done)
              value(Build.binop(:*, Build.var_ref(first), Build.var_ref(step)))
              store(start)
              runtime_call("rt_paint_column", [Build.var_ref(pointer), Build.var_ref(step), Build.var_ref(start),
                                               Build.binop(:-, Build.var_ref(last), Build.var_ref(first)),
                                               x, Build.binop(:+, top, Build.var_ref(first)), width])
              @asm.label(done)
            end

            # A column on a screen of big pixels is handed to the runtime as it is (Runtime::PaintDoubled's
            # rt_paint_column), which works out the rows and pixels across shown and draws it, with
            # the picture's record (#doubled_column_sections). The step down the picture is its height
            # in 65536ths over the height drawn, and a division of 32 bits is a routine of a bit at a
            # time, so the runtime reads the step for a height below STEP_TABLE_HEIGHTS from a table
            # worked out while the game is built, and only a taller column divides here. The table
            # holds the division's own answers, so nothing changes but the time.
            def emit_doubled_column(node)
              @doubled_column_pictures[node.name] = true
              @divides = true # a column taller than the step table divides (Runtime::Int32's rt_div32)
              numbers = Runtime::PaintDoubled.column_numbers(@memory)
              emit_column_number(value_node(node.height), numbers.height)
              # A height of nought or less draws nothing, and the others are not worked out.
              done = fresh("no_height")
              @asm.lda(@asm.direct(numbers.height + 2))
              @asm.branch_long(:bmi, done)
              @asm.ora(@asm.direct(numbers.height))
              @asm.branch_long(:beq, done)
              [[node.slice, numbers.slice], [node.x, numbers.x], [node.top, numbers.top]].each do |part, at|
                emit_column_number(value_node(part), at)
              end
              emit_column_number(Build.int(node.width || 1), numbers.width)
              record = column_record_label(node.name)
              @asm.lda(@asm.imm(record))
              @asm.sta(@asm.direct(numbers.record))
              @asm.lda(@asm.bank_of(record))
              @asm.sta(@asm.direct(numbers.record + 2))
              call_routine("rt_paint_column")
              @asm.label(done)
            end

            # The number +node+ written to the direct page at +at+: a variable's or a number's two
            # halves straight there, anything else worked out first, which leaves it in R0.
            def emit_column_number(node, at)
              halves = halves_in_place(node)
              unless halves
                value(node)
                return if at == R0

                halves = [@asm.direct(R0), @asm.direct(R0 + 2)]
              end
              halves.each_with_index do |half, i|
                @asm.lda(half)
                @asm.sta(@asm.direct(at + (i * 2)))
              end
            end

            def column_record_label(name) = "column record of #{name}"

            def column_starts_label(name) = "column starts of #{name}"

            def column_steps_label(picture_height) = "column steps #{picture_height}"

            # For each picture drawn a column at a time on big pixels, its record (Runtime::PaintDoubled's
            # RECORD_STARTS and the rest); and for each height of picture among them, its steps for
            # every height below STEP_TABLE_HEIGHTS (none for a height of nought, which draws nothing)
            # and the code that draws a column of it whole at each height on the screen
            # (Runtime::PaintDoubled.scaler_sections).
            def doubled_column_sections
              heights = []
              records = @doubled_column_pictures.each_key.map do |name|
                image = @cache.image(picture_named(name))
                heights |= [image.height]
                asm = W65816.new(column_record_label(name), holds: Picture::ART)
                asm.label(column_record_label(name))
                asm.data_words(image.width, image.height)
                asm.data_longs(column_steps_label(image.height))
                asm.data_bytes(0)
                (0..Runtime::PaintDoubled::HEIGHT).each do |tall|
                  asm.data_longs(Runtime::PaintDoubled.scaler_label(image.height, [tall, 1].max))
                  asm.data_bytes(0)
                end
                starts = column_starts_label(name)
                @column_flags.fetch(starts).each_with_index do |flag, slice|
                  asm.data_longs("#{starts}, column #{slice}")
                  asm.data_bytes(flag)
                end
                asm.section
              end
              records + heights.flat_map do |picture_height|
                steps = W65816.new(column_steps_label(picture_height), holds: Picture::ART)
                steps.label(column_steps_label(picture_height))
                Runtime::PaintDoubled::STEP_TABLE_HEIGHTS.times do |tall|
                  step = tall.zero? ? 0 : IR::Int32.div(picture_height << Reference::FIXED, tall)
                  steps.data_words(step & 0xFFFF, step >> 16)
                end
                scalers = Runtime::PaintDoubled.scaler_sections(picture_height, copy: @memory[Runtime::PaintDoubled::COPY],
                                                                                holds: COLUMN_CODE, most_bytes: ROWS_A_SECTION)
                # Named for a profile, as the game's routines are.
                scalers.each { |section| @section_routines[section.name] = "columns of pictures #{picture_height} rows tall" }
                [steps.section, *scalers]
              end
            end

            # Each picture's rows, as many to a section as fit.
            def picture_row_sections
              sections = []
              asm = nil
              bytes = 0
              @painted_art.pictures.each do |picture|
                @painted_art.rows(picture).each_with_index do |row, number|
                  if asm.nil? || bytes + row.bytesize > ROWS_A_SECTION
                    sections << asm.section if asm
                    asm = W65816.new("paint rows #{sections.length}", holds: Picture::ART)
                    bytes = 0
                  end
                  asm.label("paint row #{picture.number}.#{number}")
                  asm.data_bytes(row.bytes)
                  bytes += row.bytesize
                end
              end
              sections << asm.section if asm
              sections
            end

            def value_node(operand) = operand.is_a?(Integer) ? Build.int(operand) : operand

            def place_of_color(color)
              unless color.is_a?(Integer) || color.is_a?(Symbol) || color.is_a?(String)
                raise LoweringError,
                      "A painted screen keeps its colours in a palette that is made when the game is built. " \
                      "A colour the game works out as it runs cannot be painted. " \
                      "To fix this, name each colour, or paint it once before `game_loop`."
              end

              @painted_art.place_of(Graphics::Color.resolve(color))
            end

            # Reference#exec_clear_screen.
            def emit_clear_screen(node)
              runtime_call("rt_paint_clear", [Build.int(place_of_color(node.color))])
            end

            # Reference#exec_fill_rect and #exec_draw_rect_at: the same rectangle.
            def emit_fill_rect(node)
              emit_fill_call([*[node.x, node.y, node.w, node.h].map { |edge| value_node(edge) },
                              Build.int(place_of_color(node.color))])
            end

            # Reference#exec_pixel: a rectangle one pixel square.
            def emit_pixel(node)
              emit_fill_call([value_node(node.x), value_node(node.y), Build.int(1), Build.int(1),
                              Build.int(place_of_color(node.color))])
            end

            # rt_paint_fill with +args+; or, when every one is a number written in the program from
            # nought to 65535, rt_paint_fill_small with their low halves alone: half the stores here,
            # and on a pass the same as the last, half the words compared (Runtime::Paint#emit_fill_small).
            def emit_fill_call(args)
              known = args.map { |arg| folded(arg) }
              unless known.all? { |number| number&.between?(0, 0xFFFF) }
                return emit_small_fill_call(args) if args.all? { |arg| proven_in_unsigned_half?(arg) }

                return runtime_call("rt_paint_fill", args)
              end

              known.each_with_index do |number, i|
                at = @asm.direct(Memory.register(i))
                next @asm.stz(at) if number.zero?

                @asm.lda(number)
                @asm.sta(at)
              end
              call_routine("rt_paint_fill_small")
            end

            # rt_paint_fill_small given +args+, each proven from nought to 65535
            # (#proven_in_unsigned_half?): only the low half of each is worked out, kept on the
            # stack until all are, since working one out may use the registers the others go in.
            def emit_small_fill_call(args)
              folded_args = args.map { |arg| folded(arg) }
              worked = args.each_index.reject { |i| folded_args[i] }
              worked.each do |i|
                emit_low_half(args[i], 16)
                @asm.pha
              end
              worked.reverse_each do |i|
                @asm.pla
                @asm.sta(@asm.direct(Memory.register(i)))
              end
              folded_args.each_with_index do |number, i|
                next unless number

                at = @asm.direct(Memory.register(i))
                next @asm.stz(at) if number.zero?

                @asm.lda(number)
                @asm.sta(at)
              end
              call_routine("rt_paint_fill_small")
            end

            # Is +arg+, a number or a node, proven to stay from nought to 65535 where the game works
            # it out, as a place or a size that comes from a counted loop's number does? Its high
            # half is then nought, which rt_paint_fill_small leaves out of what it compares.
            def proven_in_unsigned_half?(arg)
              return folded(arg)&.between?(0, 0xFFFF) || false unless arg.is_a?(Node) && folded(arg).nil?

              range = proven_range(arg)
              !range.nil? && !range.begin.nil? && !range.end.nil? && range.begin >= 0 && range.end <= 0xFFFF
            end

            # Reference#exec_inside: painting held to the rectangle while the children run, and the
            # area there was before given back after, from the stack — so an `inside` in a routine
            # called from inside another's hands the caller's area back.
            def emit_inside(node)
              area = @memory[Runtime::Paint::AREA]
              words = Runtime::Paint::AREA_WORDS
              words.times do |i|
                @asm.lda(@asm.abs(area + (i * 2)))
                @asm.pha
              end
              runtime_call("rt_paint_area", [node.x, node.y, node.w, node.h].map { |edge| value_node(edge) })
              emit_children(node)
              (words - 1).downto(0) do |i|
                @asm.pla
                @asm.sta(@asm.abs(area + (i * 2)))
              end
            end

            # Reference#exec_blit.
            def emit_blit(node)
              number = keep_runs_for(picture_number(node.name), node.x)
              runtime_call("rt_paint_blit", [Build.int(number), value_node(node.x), value_node(node.y)])
            end

            # Reference#exec_blit_pose: one of the poses, by the number the game works out.
            def emit_blit_pose(node)
              list = picture_list(node.poses.map { |name| keep_runs_for(picture_number(name), node.x) })
              runtime_call("rt_paint_blit_one_of", [Build.int(list), node.index, value_node(node.x), value_node(node.y)])
            end

            # Reference#exec_draw_text: the words as a picture in their colour — or, with a colour
            # picked while the game runs, one of two pictures, the picked one when +showing+ is not
            # nought.
            #
            # Text whose colour is picked as the game runs is painted in an ink of its own, where
            # there is a place of the colour list to spare for one: a third picture of the words,
            # painted in the ink's place, whose colour is set as the text is drawn
            # (Runtime::Paint's rt_paint_blit_inked). The ink's pixels are the same whichever colour
            # is picked, so text that changes only its colour paints and sends no tile: the colour
            # list changes, as the console's own games change the colour of their text. Where the
            # ink cannot stand for the colour (see the runtime) the picture in the colour is painted.
            def emit_draw_text(node)
              # Every picture here is painted at +x+, the one on the layer too when it is painted
              # instead (Runtime::TextLayer).
              shown = keep_runs_for(text_picture(node.text, node.font, node.fonts, node.color), node.x)
              unless node.picked
                layered = layer_text(node, shown)
                if layered
                  text = @text_layer_art.texts.fetch(layered)
                  return runtime_call("rt_paint_layer_text", [layered, shown, text.x, text.y].map { |n| Build.int(n) })
                end
                return runtime_call("rt_paint_blit", [Build.int(shown), value_node(node.x), value_node(node.y)])
              end

              picked = keep_runs_for(text_picture(node.text, node.font, node.fonts, node.picked), node.x)
              showing = Build.binop(:!=, value_node(node.showing), Build.int(0))
              number = text_ink(node)
              unless number
                return runtime_call("rt_paint_blit_one_of", [Build.int(picture_list([shown, picked])), showing,
                                                             value_node(node.x), value_node(node.y)])
              end

              inked = keep_runs_for(text_picture(node.text, node.font, node.fonts, @inks.fetch(number).ink), node.x)
              runtime_call("rt_paint_blit_inked", [Build.int(picture_list([shown, picked, inked])), showing,
                                                   value_node(node.x), value_node(node.y), Build.int(number)])
            end

            # The number of +node+'s text on the text layer (TextLayerArt), standing for the picture
            # +shown+, or nil when it is painted: there is no layer, it cannot go there
            # (Paint.layer_pixels), its colour's place cannot colour the layer, or its tiles do not fit.
            def layer_text(node, shown)
              return nil unless @text_layer_art

              drawn = Paint.layer_pixels(node)
              place = place_of_color(node.color)
              return nil unless drawn && TextLayerArt.place_usable?(place)

              @text_layer_art.text(node.object_id, picture: shown, x: Paint.constant_of(node.x),
                                                   y: Paint.constant_of(node.y), drawn: drawn, place: place)
            end

            # An ink and the two colours its text is drawn in.
            TextInk = Data.define(:ink, :shown, :picked)

            # The number of +node+'s ink, made the first time it is lowered (a routine can be lowered
            # more than once), or nil when there is none. The game's own colours must all fit in the
            # colour list, and they are not all met yet, so an ink takes a place only while more than
            # half the list is free, and a game has MOST_INKS at most.
            def text_ink(node)
              return nil if @doubled

              @text_inks.fetch(node.object_id) do
                @text_inks[node.object_id] =
                  if @inks.length < Runtime::Paint::MOST_INKS && @painted_art.places_left > PaintedArt::COLORS / 2
                    shown = Graphics::Color.resolve(node.color)
                    @inks << TextInk.new(ink: @painted_art.ink(shown), shown: shown, picked: Graphics::Color.resolve(node.picked))
                    @inks.length - 1
                  end
              end
            end

            # Reference#exec_draw_digit: one of the ten digits' pictures; a number outside 0 to 9 none.
            def emit_draw_digit(node)
              digits = (0..9).map { |digit| keep_runs_for(text_picture(digit.to_s, node.font, node.fonts, node.color), node.x) }
              runtime_call("rt_paint_blit_one_of", [Build.int(picture_list(digits)), node.value,
                                                    value_node(node.x), value_node(node.y)])
            end

            # Reference#exec_camera: the view moved over the painted picture (Runtime::Paint's
            # rt_paint_camera). A game whose screens are all tiled has no camera step left: the
            # builder moves its backgrounds' scroll and its sprites instead
            # (Builder::Drawing#finalize_tiled_camera). What is refused here is a game with neither
            # kind of screen: a turning one alone, or none that it paints.
            #
            # A game with screens of tiles and a scene with no `screen` line that paints nothing
            # has the window written for that scene, and there is no painted picture for it to
            # move.
            def emit_camera(node)
              unless painted?
                raise LoweringError, CAMERA_ON_TILES if @program.walk.none? { |n| n.kind == :screen && n.mode == :tiled }

                return
              end

              runtime_call("rt_paint_camera", [value_node(node.x), value_node(node.y)])
            end

            CAMERA_ON_TILES = "This game moves the camera, but it paints no picture and has no tiled " \
                              "screen. So the camera has nothing to move. To fix this, say " \
                              "`screen :tiled`, or paint a picture for the camera to move."

            # The painted sprites' repaint (IR::Nodes::If#sprite_repaint): the statements side by
            # side that rub every sprite out and draw each again, written from the first of them,
            # which the others then leave out. Where each sprite is as it was last drawn and nothing
            # has painted since, none of it runs: running it would give the picture that is there.
            def emit_sprite_repaint(node)
              around = node.parent.children
              at = around.index { |each| each.equal?(node) }
              return if at.positive? && repaint_statement?(around[at - 1])

              statements = around.drop(at).take_while { |each| repaint_statement?(each) }
              unless @memory.reserved?(Runtime::Paint::SPRITES_AS_DRAWN)
                return statements.each { |each| emit_control_flow_statement(each) }
              end

              emit_repaint_unless_unchanged(statements)
            end

            def repaint_statement?(node) = node.kind == :if && !node.sprite_repaint.nil?

            def emit_repaint_unless_unchanged(statements)
              draws = statements.select { |each| each.sprite_repaint == :draw }
              sprites = draws.map { |each| drawn_from(each) }
              as_drawn = @memory[Runtime::Paint::SPRITES_AS_DRAWN]
              again = fresh_label("repaint")
              done = fresh_label("repainted")
              @asm.lda(@asm.abs(as_drawn))
              @asm.branch_long(:beq, again)
              jump_if_painting_held(again) # a repaint held to part of the screen keeps less of each patch
              sprites.each { |sprite| jump_if_sprite_changed(sprite, again) }
              jump(done)
              place_label(again)
              statements.each { |each| emit_control_flow_statement(each) }
              sprites.each do |sprite|
                next unless sprite.pose

                value(sprite.pose)
                store(@drawn_poses.fetch(sprite.drawn))
              end
              jump_if_painting_held(done)
              @asm.lda(1)
              @asm.sta(@asm.abs(as_drawn))
              place_label(done)
            end

            # Jump to +label+ where painting is held to part of the screen (`inside`).
            def jump_if_painting_held(label)
              @asm.lda(@asm.abs(@memory[Runtime::Paint::AREA] + Runtime::Paint::AREA_PART))
              @asm.branch_long(:bne, label)
            end

            # The picture each painted sprite that has more than one was last repainted showing:
            # one number a sprite, shared by every frame boundary, since each draws over what the
            # last one drew. Kept before any routine is made (#keep_column_numbers says why).
            def keep_drawn_poses
              return unless @memory.reserved?(Runtime::Paint::SPRITES_AS_DRAWN)

              draws = @program.walk.select { |node| node.kind == :if && node.sprite_repaint == :draw }
              posed = draws.map { |draw| drawn_from(draw) }.select(&:pose).map(&:drawn).uniq
              @drawn_poses = posed.to_h { |drawn| [drawn, keep_local(:drawn_pose)] }
            end

            # What one painted sprite is drawn from, as its +draw+ statement says: the test it is
            # drawn on, where it is, where it was last drawn, the variable marking it drawn, and
            # which of its pictures it shows (nil where it has one).
            DrawnFrom = Data.define(:shown, :x, :y, :last_x, :last_y, :drawn, :pose)

            def drawn_from(draw)
              body = draw.children
              across, down = body.select { |each| each.kind == :copy }
              pose = body.find { |each| each.kind == :blit_pose }
              DrawnFrom.new(shown: draw.cond, x: across.src, y: down.src, last_x: across.dest, last_y: down.dest,
                            drawn: body.find { |each| each.kind == :set }.var, pose: pose&.index)
            end

            # Jump to +label+ where +sprite+ is not as it was last drawn: it is to be drawn and is
            # not, is somewhere else, or shows another picture than the one last drawn; or it is
            # drawn and is not to be.
            def jump_if_sprite_changed(sprite, label)
              hidden = fresh_label("sprite_hidden")
              checked = fresh_label("sprite_checked")
              drawn = Build.var_ref(sprite.drawn)
              jump_unless(sprite.shown, hidden)
              same = [[drawn, Build.int(1)], [Build.var_ref(sprite.x), Build.var_ref(sprite.last_x)],
                      [Build.var_ref(sprite.y), Build.var_ref(sprite.last_y)]]
              same << [sprite.pose, Build.var_ref(@drawn_poses.fetch(sprite.drawn))] if sprite.pose
              same.each { |now, before| jump_unless(Build.binop(:==, now, before), label) }
              jump(checked)
              place_label(hidden)
              jump_unless(Build.binop(:==, drawn, Build.int(0)), label)
              place_label(checked)
            end

            # Reference#exec_save_region and #exec_restore_region.
            def emit_save_region(node) = emit_patch("rt_paint_save", node)
            def emit_restore_region(node) = emit_patch("rt_paint_restore", node)

            def emit_patch(routine, node)
              place, width, height = @patches.fetch(node.buffer) do
                raise LoweringError, "the backing buffer #{node.buffer.inspect} is used and never declared"
              end
              runtime_call(routine, [Build.int(place), value_node(node.x), value_node(node.y), Build.int(width),
                                     Build.int(height)])
            end

            # Picture +number+, kept with a run of its rows for each place across modulo eight +x+ can
            # give it (Paint.shifts_reachable); returns +number+.
            def keep_runs_for(number, x)
              @painted_art.paint_at(number, Paint.shifts_reachable(x))
              number
            end

            # The number of the picture +name+ declares, made into SNES::PaintedArt's form.
            def picture_number(name)
              @painted_art.picture([:image, name]) do
                image = @cache.image(picture_named(name))
                drawn = {}
                (image.width * image.height).times do |at|
                  drawn[[at % image.width, at / image.width]] = image.color_at(at) if image.drawn_at?(at)
                end
                [image.width, image.height, drawn]
              end.number
            end

            # The number of the picture of +text+ in +font+ and +color+.
            def text_picture(text, font, fonts, color)
              resolved = color.is_a?(PaintedArt::Ink) ? color : Graphics::Color.resolve(color)
              @painted_art.picture([:text, text, font, resolved]) do
                drawn = {}
                fonts.get(font).each_pixel(text) { |x, y| drawn[[x, y]] = resolved }
                width = (drawn.keys.map(&:first).max || 0) + 1
                height = (drawn.keys.map(&:last).max || 0) + 1
                [width, height, drawn]
              end.number
            end

            # The number of the list of pictures +numbers+, made once.
            def picture_list(numbers)
              @picture_lists.index(numbers) || (@picture_lists << numbers).length - 1
            end
          end
        end
      end
    end
  end
end
