# frozen_string_literal: true

module VBlank
  class Builder
    #--
    # A pool declares a kind of thing with named fields, and room for a fixed number of them, in one
    # call. A game does not write it: it writes an Array of Structs, and the build makes a pool of
    # one drawn as sprites (RubyCompiler::DrawnArray). What the author of such a game can call on it
    # is published as DSL::ArrayOfThings and DSL::Thing.
    #
    # A concern of Builder, mixed in so `pool` stays a flat DSL verb; the Pool handle it returns
    # does the rest. A pool desugars entirely onto what already exists, one List per field, an
    # `active` column, a `free`-slot stack, and a `repeat` for iteration, so there is no new IR and
    # every backend runs it. This module just sets that storage up (once, at boot) and hands back
    # the handle.
    #++
    module Composition # :nodoc:
      Build = IR::Build  # :nodoc:

      # What spawn does when the pool is full: :drop ignores it (a safe no-op),
      # :recycle_oldest reuses the longest-lived instance so a new one always appears.
      POOL_FULL_POLICIES = %i[drop recycle_oldest stop].freeze  # :nodoc:

      # The most of the quick memory one pool may take. The console has 32KB of it, and it is
      # also where the code a frame spends its time in is kept, so a pool that took most of
      # it would push that code out to the cartridge and slow the whole game, with nothing
      # in the program to say why. A pool bigger than this is kept in the console's other
      # work memory, which is eight times the size and slower to read (see #pool). A pool
      # bigger than that memory is refused at its own line, and a game whose collections do
      # not fit the two memories together, or whose cold ones (these pools among them) do not
      # fit the roomier one, is refused by the whole-program check
      # (IR::Guardrails::Checks::IwramBudget), which adds up everything it declares.
      POOL_MAX_QUICK_BYTES = 16 * 1024  # :nodoc:

      # Declares a pool: many of one kind of thing that has state and behaves, such as bullets,
      # enemies or sparks, with room for a fixed number of them.
      #
      # Name the fields with their starting values and give a `capacity`, the most instances that
      # are live at once. It returns a handle to spawn instances, to go through the live ones with
      # Pool#each, and to ask its Pool#count and Pool#full?.
      #
      # ```ruby
      # bullets = pool :bullet, x: 0, y: 0, vy: 0, capacity: 64
      # ```
      #
      # Give the pool an `image:` and each live instance draws itself as a sprite at its `x` and
      # `y`. Spawning one shows it, removing one hides it, and each gains a collision box. A pool
      # with pictures needs `x:` and `y:` fields and a `screen :tiled`. Without an image it is a
      # pure data pool, and you draw it yourself in `each`.
      #
      # ```ruby
      # enemies = pool :enemy, x: 0, y: 0, hp: 3, capacity: 16, image: :ufo
      # enemies.each { |e| e.y += 1; e.remove if bullet.overlaps?(e) }
      # ```
      #
      # By default a spawn onto a full pool does nothing. Pass `on_full: :recycle_oldest`, the usual
      # choice for particles and effects, so that a new spawn reuses the longest-lived instance and
      # a new one always appears.
      #
      # ```ruby
      # sparks = pool :spark, x: 0, y: 0, life: 0, capacity: 32, on_full: :recycle_oldest
      # ```
      #
      # A pooled thing faces and animates the way a sprite does, spelled the same way. Give the
      # pool `facing:` or `frames:` instead of `image:`, with `rate:` for either animated form. Each
      # instance holds its own direction and its own place in the cycle, so ten guards face ten ways
      # and do not march in step.
      #
      # ```ruby
      # guards = pool :guard, x: 0, y: 0, capacity: 32, rate: 6,
      #               facing: { left: [:walk_l1, :walk_l2], right: [:walk_r1, :walk_r2] }
      # guards.each { |g| g.face :left; g.x -= 1 }
      # ```
      #
      # A pool is one list for each field, and a field left at its full width costs four bytes a
      # slot to keep a direction or a flag. Name the narrow fields with `widths:` to make a big
      # pool much smaller.
      #
      # ```ruby
      # guards = pool :guard, dir: 0, hp: 0, capacity: 145, widths: { dir: :byte, hp: :byte }
      # ```
      #
      # * `name` - the pool's name, as a symbol.
      # * `capacity:` - the most instances that can be live at once.
      # * `fields` - the pool's fields, written as keywords: each field's name and its starting
      #   value.
      # * `image:` - the picture each live instance draws.
      # * `facing:` - a map from a direction to a picture, or to a list of frames.
      # * `frames:` - same-size pictures to cycle as an animation.
      # * `rate:` - how many game frames each animation step lasts. It is needed with an animation.
      # * `on_full:` - `:drop` (the default), `:recycle_oldest`, or `:stop`, which stops the game
      #   naming the pool, as a push onto a full list does. An Array of Structs is a pool that stops.
      # * `widths:` - a map from a field to how much room it takes, `:byte`, `:half` or `:word`, as
      #   a list's `width:` is. `:unsigned_half` keeps a place in 256ths of a pixel.
      # * `fast:` - `false` keeps the pool out of the quick memory, and `true` insists on it.
      # * `layout:` - how the pool sits in the console's memory: `:lists`, `:tables` or `:records`.
      #   A game names none to get the build's choice. A console has only the layouts its build
      #   makes, and naming one it lacks is an error that names the console and its layouts. The
      #   layout never changes what the game does or what a field holds.
      #--
      # Which of the console's two work memories a pool is kept in is the build's to decide, as it is
      # for a list: the quick one for what a frame touches while there is room, the roomier one for
      # the rest. A pool bigger than POOL_MAX_QUICK_BYTES cannot share the quick memory, so it is
      # kept in the roomier one whatever a frame does with it, and `fast: true` on such a pool is a
      # friendly error. The direction and the place in the cycle are a hidden slot beside the
      # fields.
      #++
      def pool(name, capacity:, image: nil, facing: nil, frames: nil, rate: nil, # :nodoc:
               on_full: :drop, widths: {}, fast: nil, layout: nil, **fields)
        declare_pool(name, fields, capacity: capacity, image: image, facing: facing, frames: frames, rate: rate,
                                   on_full: on_full, widths: widths, fast: fast, layout: layout)
      end

      # The pool itself, for `pool` and for an Array of Structs kept as one (DSL::StructArray),
      # which hands its fields as a Hash, so a field may share a name with one of `pool`'s own
      # words (`capacity`, `rate`). +struct_fields+ marks such an Array: its things read each
      # field through the field's own handle, never as a method of Pool::Instance, so a field may
      # share a name with one of those too (`index`, `left`), as a Struct member may in Ruby.
      def declare_pool(name, fields, capacity:, image: nil, facing: nil, frames: nil, rate: nil,  # :nodoc:
                       on_full: :drop, widths: {}, fast: nil, layout: nil, struct_fields: false)
        validate_pool!(name, capacity, fields, struct_fields: struct_fields)
        validate_on_full!(name, on_full)
        validate_pool_widths!(name, fields, widths)
        fields.each { |field, default| check_width_holds_fractions!(name, field, default, widths.fetch(field, :word)) }
        widths = kept_unsigned_halves(widths) { |field| DSL::Pool.field_list(name, field) }
        refuse_pool_layout_not_kept!(name, layout)
        refuse_field_spelled_as_pool_word!(name, facing: facing, frames: frames, rate: rate, fast: fast)
        art = pool_art!(name, image: image, facing: facing, frames: frames, rate: rate, fields: fields)
        handle = DSL::Pool.new(self, name, fields, capacity, image: image, hitbox: art&.hitbox, on_full: on_full,
                                                        art: art)
        note_made_in_part(name) # what a part's `initialize` puts in goes in once (Builder#once_for_part)
        # A pool too big to share the quick memory is kept out of it, as though the game had
        # set `fast: false` — unless it set `fast: true`, which is then a friendly error.
        bytes = pool_bytes(handle, fields, widths)
        refuse_pool_no_memory_holds!(handle, fields.size, bytes) if bytes > console.largest_memory_bytes
        if bytes > POOL_MAX_QUICK_BYTES
          # The two memories `fast:` picks between are the Advance's; on other consoles it changes
          # nothing.
          advance = console.name == Console::ADVANCE.name
          refuse_oversized_fast_pool!(handle, fields.size, bytes) if fast && advance
          fast = false
        end
        handle.fast = fast # the lists a pool gains later go where the rest of it went
        setup_pool_storage(handle, capacity, fields, widths, fast)
        setup_pool_art(handle, capacity, art, widths, fast) if art
        record_pool_shape(handle, fields, widths, layout)
        declared_pools << handle
        add_part_member(:pool, handle)
        handle
      end

      # --- the seam between a pool and the build (see Pool#func) ---
      #
      # A pool declares its routines through here and marks where its walks are; what those two
      # facts mean is settled at the end of the build, when every routine's body exists.

      # Declare +name+ as a routine of +pool+, working on one instance at a time. Its body is
      # built at the end like any routine's, and is handed the instance the pool is walking
      # when it runs — a routine is emitted once, so that is the only instance it can mean.
      # Seam between a Pool and the build, behind `pool.func`: declares one of its routines. Documented on `pool.func`.
      def declare_instance_routine(pool, name, &block)  # :nodoc:
        pool.instance_routines << name
        instance_routines[name] = pool
        declare_func(name, wrote: "#{pool.name}.func :#{name}") do
          own_var = pool.build_routine_body(name, &block)
          ensure_var(own_var) if own_var
        end
      end

      # A walk of +pool+ wrote down which instance it is on. Kept so the writes can be taken
      # out again if no routine of that pool ever reads them, and so the calls inside the walk
      # can be told from the calls outside it.
      # Seam between a Pool and the build, behind `pool.func`: remembers where a walk is. Documented on `pool.func`.
      def record_walk_instance_writes(pool, *nodes)  # :nodoc:
        (@pool_walks ||= []) << [pool, nodes]
      end

      # A fresh variable for one walk to keep the instance the walk around it was on.
      # Seam between a Pool and the build, behind `pool.func`: tells a routine which instance it ran for. Documented on `pool.func`.
      def pool_walk_scratch_var  # :nodoc:
        @pool_walk_seq = @pool_walk_seq.to_i + 1
        :"__pool_walk_#{@pool_walk_seq}"
      end

      # Give +pool+ a hidden slot per instance holding which other list of colours it is drawn
      # with, the first time one is told to draw with one (see Pool#draw_with). Every slot
      # starts in its own colours.
      # Hook behind `draw_with` on a pool: gives it somewhere to keep its choice of colours. Documented on `colors` and `draw_with`.
      def make_pool_recolorable(pool)  # :nodoc:
        at_boot(Build.list_new(pool.colors_list, pool.capacity, width: :byte, fast: pool.fast,
                                                                full_of: Build::NO_RECOLOR))
        # ...and each of the pool's sprites reads the colours of the thing at its place in the
        # drawing order: copied there (see Pool#stacked_list), or read through the order.
        unless pool.read_through_order?
          at_boot(Build.list_new(pool.stacked_list(:colors), pool.capacity, width: :byte, fast: pool.fast,
                                                                            full_of: Build::NO_RECOLOR))
        end
        pool.stacked_objects.each_with_index do |node, place|
          node.recolor = pool.stacked_at(:colors, pool.rank_at_place(place))
        end
      end

      private

      # Every pool the game declared, in the order it declared them.
      def declared_pools = @declared_pools ||= []

      # A slot of two bytes read back with no sign, 0 to 65535: `width: :unsigned_half`, for a
      # place kept in 256ths of a pixel, which reaches past the 32767 a `:half` holds and never
      # goes below nought. Nothing in a backend knows this width. The list is a list of whole words,
      # and once the game is written every number put into it is ANDed with 65535 first
      # (#finalize_unsigned_halves): the low sixteen bits, which is what the slot keeps, in the
      # arithmetic every backend already does. So the interpreter and each lowering agree with no
      # work of their own, and a console that can keep such a list in two bytes finds it proven to
      # hold 0..65535 (Backends::NumberRanges#unsigned_half_lists) and does (the Super Nintendo,
      # the Color).
      UNSIGNED_HALF = :unsigned_half  # :nodoc:

      # The lists declared to hold 0..65535, by name.
      def unsigned_half_lists = @unsigned_half_lists ||= Set.new

      # +widths+ ({key => width}) with each :unsigned_half a whole word, and the list the block names
      # for its key noted as one (#finalize_unsigned_halves).
      def kept_unsigned_halves(widths)
        widths.to_h do |key, width|
          next [key, width] unless width == UNSIGNED_HALF

          unsigned_half_lists << yield(key)
          [key, :word]
        end
      end

      # Every number put into a list declared :unsigned_half ANDed with 65535: what it starts full
      # of, each item written or pushed, what a fill writes, and each item a load from save memory
      # put in, since a save holds whatever was written to its bytes. A copy of a table into one is
      # refused, since a table keeps its entries as they are. The other statements that change a
      # list move items it holds already, or (a pack) write a list only VBlank makes.
      def finalize_unsigned_halves
        return if unsigned_half_lists.empty?

        @program.walk.to_a.each do |node|
          next unless node.respond_to?(:name) && unsigned_half_lists.include?(node.name)

          case node.kind
          when :list_new then node.set_operand(:full_of, node.full_of & 0xFFFF) if node.full_of.is_a?(Integer)
          when :list_set, :list_push, :list_fill then node.set_operand(:value, low_sixteen_bits(node.value))
          when :list_copy then refuse_unsigned_half_copy!(node.name)
          when :save_load_list then add_after(node, unsigned_half_mask_loop(node))
          end
        end
      end

      def low_sixteen_bits(value) = Build.binop(:&, value, Build.int(0xFFFF))

      # Each item of the list +load+ (a save_load_list) filled ANDed with 65535, counted in the
      # load's own counter and leaving it at nought, as the load does.
      def unsigned_half_mask_loop(load)
        item = Build.list_get(load.name, Build.var_ref(load.index))
        [Build.repeat(Build.list_len(load.name), load.index, Build.list_set(load.name, Build.var_ref(load.index), low_sixteen_bits(item))),
         Build.set(load.index, 0)]
      end

      # +statements+ put straight after +node+ in its parent.
      def add_after(node, statements)
        parent = node.parent
        statements.each do |statement|
          statement.parent = parent
          statement.default_source!(node.source)
        end
        at = parent.children.index { |child| child.equal?(node) }
        parent.children.insert(at + 1, *statements)
      end

      def refuse_unsigned_half_copy!(name)
        raise ArgumentError, "The list #{name.inspect} holds numbers from 0 to 65535 (width: :unsigned_half). A copy " \
                             "from a table cannot go into it. To fix this, give the list the width of the table."
      end

      # A fraction is kept as a whole number of its smallest steps, and below nought too, so 0..65535
      # of those steps is a range no game means. A pool's field is refused where the pool is
      # declared (#check_width_holds_fractions!).
      def refuse_unsigned_half_fractions!(name, bits)
        return unless bits && unsigned_half_lists.include?(name)

        raise ArgumentError, "The list #{name.inspect} holds fractions, and width: :unsigned_half is only for whole numbers " \
                             "from 0 to 65535. To fix this, keep whole numbers in it (a place in 256ths of a pixel, " \
                             "for example), or give it the width :word."
      end

      # A fraction is kept as a whole number of its smallest steps, sixteen bits of them below the
      # point, so a narrow slot would keep the steps and drop the whole part.
      def refuse_narrow_fractions!(name, width)
        return unless %i[byte half].include?(width)

        raise ArgumentError, "#{collection_words(name, opening: true)} holds fractions, and `width: :#{width}` is too small for one. " \
                             "A fraction needs a whole word. To fix this, remove `width:`.#{Messages::AuthorSource.at_author_line}"
      end

      # A spriteful pool never told to draw with other colours takes back the writes its
      # spawns made in case it was (see Pool#drop_unused_color_resets).
      def finalize_pool_colors
        (@spriteful_pools || []).each(&:drop_unused_color_resets)
      end

      # Which pool each instance routine belongs to.
      def instance_routines = @instance_routines ||= {}

      # A walk that nobody asked to be told about costs nothing. Writing down which instance a
      # walk is on is only worth anything to a routine that reads it, so a pool with no routine
      # of its own has those writes taken out again here — a pool of sixty bullets drawn inline
      # is left exactly as it was before any of this.
      def finalize_pool_walks
        (@pool_walks || []).each do |pool, nodes|
          if pool.instance_routines.empty?
            nodes.each { |node| node.parent&.children&.delete(node) }
          else
            nodes.each { |node| ensure_var(node.var) }
          end
        end
        (@pool_walks || []).map(&:first).uniq.each do |pool|
          pool.drop_unread_current_writes unless pool.instance_routines.empty?
        end
      end

      # A routine that works on one instance runs on the instance its pool is walking. Called
      # from anywhere else there is no such instance, and it would quietly run on whichever one
      # was walked last — so that is refused here, where the whole program can be seen.
      #
      # The rule is the one that can be read off the page: call it from inside a walk of its
      # pool, or from another routine of that pool. A plain routine in between is refused too,
      # and the advice is to make that one a routine of the pool as well, which is what it is.
      def verify_instance_routines!
        return if instance_routines.empty?

        @program.walk do |node|
          node.callees.each do |target|
            pool = instance_routines[target] or next
            next if inside_walk?(node, pool) || instance_routines[enclosing_func(node)] == pool

            raise ArgumentError, outside_walk_message(target, pool, node)
          end
        end
      end

      # Is +node+ under a loop that is a walk of +pool+? The body of the loop is the walk; the
      # statements beside it, in the same routine or game loop, are not.
      def inside_walk?(node, pool)
        up = node.parent
        up = up.parent while up && !(up.kind == :repeat && up.pool_walk&.pool == pool.name)
        !up.nil?
      end

      # The routine a statement sits in, or nil for one in the program's own body.
      def enclosing_func(node)
        up = node.parent
        up = up.parent while up && up.kind != :func
        up&.name
      end

      # The game line that wrote +node+, as "hero.rb:42: ", or nothing where the node has none.
      def source_prefix(node)
        up = node
        up = up.parent while up && up.source.nil?
        up ? "#{Messages::AuthorSource.file_and_line(up.source)}: " : ""
      end

      def outside_walk_message(target, pool, node)
        "#{source_prefix(node)}`call :#{target}` is outside a walk of `pool :#{pool.name}`. The routine :#{target} " \
          "works on one instance, and a walk is what says which instance that is. To fix this, " \
          "call it inside `#{pool.name}s.each { |#{pool.name}| ... }`. Or call it from another " \
          "routine of `pool :#{pool.name}`."
      end

      # What a pool's instances look like, worked out once for the whole pool: the
      # pictures they can show, how a slot's own number picks one of them, and the
      # collision box they all share. Nil for a pure-data pool.
      #
      # +poses+ is every picture, flattened; +dirs+ maps a direction name to its row;
      # +per_dir+ is how many frames each direction has (1 for a still pose). Those three
      # are exactly what a `sprite` works out for itself — this is the same answer for
      # many of a thing at once.
      PoolArt = Data.define(:poses, :dirs, :per_dir, :rate, :hitbox) do  # :nodoc:
        # A pool faces when it was given a direction per picture, and animates when a slot
        # has more than one picture to run through — the frames of its direction for a
        # directional animation, or the whole flipbook where there are no directions.
        def faces? = !dirs.nil? && !dirs.empty?
        def animates? = cycle_length > 1

        def cycle_length = faces? ? per_dir : poses.length
      end

      def pool_art!(name, image:, facing:, frames:, rate:, fields:)
        posed = facing || frames
        reject_two_pool_pose_sources!(name, image: image, facing: facing, frames: frames)
        return nil unless image || posed

        refuse_unspritable_pool!(name, fields)
        return single_picture_art(name, image) unless posed

        validate_animation!(name, facing, frames, rate, subject: "pool")
        poses, dirs, width, height, per_dir = resolve_sprite_art(name, facing, frames, subject: "pool")
        PoolArt.new(poses: poses, dirs: dirs, per_dir: per_dir, rate: rate,
                    hitbox: collision_box(name: name, images: poses, width: width, height: height, hitbox: nil))
      end

      def reject_two_pool_pose_sources!(name, image:, facing:, frames:)
        given = { "image:" => image, "facing:" => facing, "frames:" => frames }.compact.keys
        return if given.length < 2

        raise ArgumentError,
              "#{pool_words(name, opening: true)} was given #{given.join(' and ')}. They all say which pictures " \
              "its things show. Use only one."
      end

      def single_picture_art(name, image)
        size = @images[image] or
          raise ArgumentError,
                "#{pool_words(name, opening: true)} draws image :#{image}, but no `image :#{image}` is made " \
                "yet. To fix this, make the image above the line that makes #{pool_words(name)}."

        PoolArt.new(poses: [image], dirs: nil, per_dir: 1, rate: nil,
                    hitbox: collision_box(name: image, images: [image], width: size[0], height: size[1],
                                          hitbox: nil))
      end

      # `widths:` names the fields that hold less than a whole 32-bit number, which is nearly
      # all of them in a real game — a direction, a state number, a countdown, how many hit
      # points are left, and every plain yes-or-no flag fit in a byte. A pool is one list per
      # field, so a byte-wide field is a quarter of the memory of a word-wide one, and on a
      # pool of any size that is the difference between the game's hot code fitting in the
      # console's fast memory and not.
      def validate_pool_widths!(name, fields, widths)
        unless widths.is_a?(Hash)
          raise ArgumentError,
                "pool :#{name} got widths: #{widths.inspect}. widths: names a field and how big it is, " \
                "like widths: { dir: :byte, hp: :byte }."
        end
        unknown = widths.keys - fields.keys
        unless unknown.empty?
          raise ArgumentError,
                "#{pool_words(name, opening: true)} gives a width for :#{unknown.first}, which is not one of " \
                "its fields. Its fields are #{fields.keys.join(', ')}."
        end
        bad = widths.find { |_, width| !Build::ELEMENT_BYTES.key?(width) && width != UNSIGNED_HALF }
        return if bad.nil?

        raise ArgumentError,
              "#{pool_words(name, opening: true)} gives field :#{bad.first} the width #{bad.last.inspect}. A " \
              "width must be :byte (-128..127), :half (-32768..32767), :unsigned_half (0..65535) or :word."
      end

      # How a message names the pool +name+: the Array of Structs the game wrote, or its `pool`
      # line (Builder#collection_words).
      def pool_words(name, opening: false) = collection_words(name, verb: :pool, opening: opening)

      # How the game makes a field narrower: `narrow` in its Struct's block, or `widths:` on a
      # `pool` line.
      def narrow_field_words(name, field = :hp)
        collections_from_arrays.key?(name) ? "`narrow #{field}: :byte` in the Struct's block" : "`widths: { #{field}: :byte }`"
      end

      # The ways a console can keep a pool in memory (Console::Description#pool_layouts): as a list
      # for each field, as tables side by side read with one index, or as a record for each thing.
      POOL_LAYOUTS = %i[lists tables records].freeze  # :nodoc:

      # `layout:` names how the console keeps the pool. A game that names none builds as the
      # console's build chooses, so it only needs one to insist; a console that has no such way
      # refuses it here, before anything is built.
      def refuse_pool_layout_not_kept!(name, layout)
        return if layout.nil?

        unless POOL_LAYOUTS.include?(layout)
          raise ArgumentError, "pool :#{name} got layout: #{layout.inspect}. A pool layout is :lists, :tables or :records."
        end
        kept = console.pool_layouts
        return if kept.include?(layout)

        raise ArgumentError,
              "pool :#{name} asks for layout: #{layout.inspect}. The #{console.title} keeps a pool only as " \
              "#{kept.map(&:inspect).join(' or ')}. Remove layout:, or name one of these."
      end

      # What the pool is, on the program, for a lowering that keeps it its own way (IR::PoolShape).
      def record_pool_shape(pool, fields, widths, layout)
        stacks = [pool.free_list, pool.retired_list]
        shape = IR::PoolShape.new(
          name: pool.name, capacity: pool.capacity,
          fields: fields.keys.map { |field| IR::PoolField.new(name: field, list: pool.field_list(field), width: widths.fetch(field, :word)) },
          slot_lists: pool_lists(pool, fields, widths).except(*stacks), stack_lists: stacks,
          vars: { head: pool.head_var, tail: pool.tail_var, count: pool.count_var, current: pool.current_var,
                  walking: pool.walking_var },
          layout: layout, link_lists: [pool.next_list, pool.prev_list]
        )
        @program.pools = (@program.pools || []) + [Ractor.make_shareable(shape)]
      end

      # A field that carries a fraction cannot be narrowed by this, and saying so is better
      # than a game quietly losing the bottom of every speed: the scale a fraction is kept at
      # already uses most of a word.
      def check_width_holds_fractions!(name, field, default, width)
        return if width == :word || DSL::Fraction.bits_of(default).nil?

        if collections_from_arrays.key?(name)
          raise ArgumentError,
                "#{pool_words(name, opening: true)} keeps :#{field} in a #{width}, and a line puts a fraction " \
                "into :#{field}. A fraction needs a whole word. To fix this, remove :#{field} from `narrow`, " \
                "or keep only whole numbers in it."
        end
        raise ArgumentError,
              "pool :#{name} gives field :#{field} the width :#{width}, but it was declared with " \
              "#{default.inspect}, so it holds a fraction. A fraction needs a whole word. Remove the " \
              "width, or declare the field with a whole number."
      end

      def validate_pool!(name, capacity, fields, struct_fields: false)
        raise ArgumentError, "A pool needs a name that is a Symbol. Got #{name.inspect}." unless name.is_a?(Symbol)
        unless DSL::Whole.positive?(capacity)
          raise ArgumentError, "pool :#{name} needs a positive capacity. Got #{Messages::PlainWords.words_for_given(capacity)}."
        end

        refuse_pool_name_with_stray_underscores!(name)
        refuse_field_named_like_instance_method!(name, fields) unless struct_fields
      end

      # How much memory a pool takes, counted as it is built: every list it is made from, each
      # exactly `capacity` slots long and as wide as it was declared. Those are the lists
      # #pool_lists and #pool_stacking_lists hand to the build, read here rather than added up
      # a second way — a count kept on its own had drifted until it refused a pool a third the
      # size of the ceiling, by rounding the capacity up to a power of two (only a list the
      # game shifts is rounded, and a pool has none) and taking every field for a whole word.
      #
      # The one list not in it is the colours an instance is drawn with, a byte a slot, which
      # a pool gains only when some instance is first told `draw_with` — later than this.
      def pool_bytes(pool, fields, widths)
        lists = pool_lists(pool, fields, widths)
        lists = lists.merge(pool_stacking_lists(pool, widths)) if pool.spriteful?
        pool.capacity * lists.sum { |_, width| Build::ELEMENT_BYTES.fetch(width) }
      end

      # A pool bigger than the roomiest memory fits nowhere. A pool is kept whole in one
      # memory (on the Advance, one over the quick memory's ceiling goes in the roomier one),
      # so this is the most one pool can be, whatever else the game declares. It is refused
      # here, at the line that wrote it and by its own name: the whole-program check asks only
      # whether everything fits the memories added together, which on the Advance a pool a
      # little over this size still does. (On a console with one memory, the Color, the
      # whole-program check is the stricter of the two, since the build keeps part of that
      # memory for itself.) The size is the console's the game is built for
      # (Console::Description#largest_memory_bytes).
      def refuse_pool_no_memory_holds!(pool, field_count, bytes)
        raise ArgumentError,
              "#{pool_words(pool.name, opening: true)} has room for #{pool.capacity} things of #{field_count} " \
              "fields each. It needs about #{bytes / 1024}KB. It is kept whole in one memory. The largest memory " \
              "of a #{console.title} holds #{console.largest_memory_bytes / 1024}KB. To fix this, use a smaller " \
              "capacity. Or use fewer fields. Or keep fields in less memory, like #{narrow_field_words(pool.name)}."
      end

      # A pool that insists on the quick memory and is too big to share it. `fast: true` is
      # the game declaring it knows better than the build where the pool goes, so the build does
      # not quietly put it somewhere else: it says why not, and what gives the pool room.
      def refuse_oversized_fast_pool!(pool, field_count, bytes)
        quick = Messages::PlainWords::QUICK_MEMORY
        raise ArgumentError,
              "#{pool_words(pool.name, opening: true)} has room for #{pool.capacity} things of #{field_count} " \
              "fields each. It needs about #{bytes / 1024}KB. `fast: true` keeps it in the console's #{quick}, " \
              "and a pool there can use #{POOL_MAX_QUICK_BYTES / 1024}KB at most. The console has only 32KB of " \
              "#{quick} in total, and the game's code is kept there too. To fix this, remove `fast: true`. Then " \
              "the build keeps it in the roomier memory of the console, which is slower to read. Or use a " \
              "smaller capacity. Or use fewer fields. Or keep fields in less memory, like " \
              "#{narrow_field_words(pool.name)}."
      end

      # Every list a pool keeps its instances in, and how wide a slot of each is, in the
      # order they are made: list => width.
      #
      # A field is as wide as the game declared, a whole word unless `widths:` narrowed it.
      #
      # The pool's own bookkeeping is narrowed without being asked, because unlike a field
      # the framework knows exactly what these hold. The active column is a yes or a no, so
      # it is a byte whatever the pool is; the free stack holds slot numbers, so it is as
      # wide as the largest slot number needs and no wider. Together they are two of a
      # pool's lists — on one with a dozen fields that is a modest saving, and on a small
      # one it is a sixth of the whole pool, for nothing anybody has to write.
      #
      # A posed pool keeps two more hidden slots beside its fields: which way each instance
      # faces, and where each is in its cycle. Both are small counts, so both are a byte.
      #
      # The chain that records what order the things came in holds slot numbers too, and the
      # removals a walk has not yet taken out of it are a stack of them.
      def pool_lists(pool, fields, widths)
        slot = slot_width(pool.capacity)
        lists = fields.keys.to_h { |field| [pool.field_list(field), widths.fetch(field, :word)] }
        lists[pool.active_list] = :byte
        lists[pool.free_list] = slot
        pool.pose_lists.each { |list| lists[list] = :byte }
        [pool.next_list, pool.prev_list, pool.retired_list].each { |list| lists[list] = slot }
        lists
      end

      # What each of a pool's lists holds at power-on, for the ones made full of one value: a
      # nought in every field, the active column and the poses, and "no slot" in both links of
      # the chain. The free stack is full of the slot numbers, a different one each, so it is
      # filled a slot at a time (see #build_pool_fill); the removals not yet taken out of the
      # chain start as none.
      def pool_list_starts(pool)
        starts = pool.field_names.to_h { |field| [pool.field_list(field), 0] }
        starts[pool.active_list] = 0
        pool.pose_lists.each { |list| starts[list] = 0 }
        starts[pool.next_list] = DSL::Pool::NONE
        starts[pool.prev_list] = DSL::Pool::NONE
        starts
      end

      # The lists a drawn pool's things are copied into each frame, in the order they are
      # drawn, as list => width: where each is, at the width its x and y fields have, and
      # which picture when there is a choice. A pool read through its order keeps the order
      # alone (Pool#read_through_order?).
      def pool_stacking_lists(pool, widths)
        return { pool.draw_order_list => :half } if pool.read_through_order?

        kept = { x: widths.fetch(:x, :word), y: widths.fetch(:y, :word) }
        kept[:pose] = pool.art.poses.length <= 128 ? :byte : :half if pool.posed?
        kept.transform_keys { |part| pool.stacked_list(part) }
      end

      # The names the framework makes for a pool put the pool's name before two underscores
      # (see Messages::MadeNames), so the name itself can hold no pair of them and cannot end
      # in one — or the lists of one pool could be read as another's.
      def refuse_pool_name_with_stray_underscores!(name)
        return if Messages::MadeNames::POOL_NAME.match?(name.to_s)

        raise ArgumentError,
              "pool #{name.inspect} cannot have that name. A pool name must not end with an underscore, " \
              "and must not contain two underscores together. Use a name like :guard or :guard_walk."
      end

      # A field is read off an instance by its name (`guard.hp`), so a field called what an
      # instance already answers to — `remove`, `index`, `left`, `move` — could never be
      # read: the name would mean the method. Those are the only names a field cannot have.
      def refuse_field_named_like_instance_method!(name, fields)
        taken = fields.keys & DSL::Pool::Instance.public_instance_methods
        return if taken.empty?

        raise ArgumentError,
              "pool :#{name} cannot have a field named :#{taken.first}. Each instance of a pool already has a " \
              "`#{taken.first}` of its own, and `instance.#{taken.first}` means that one. " \
              "Use a different name for the field."
      end

      # `pool` has words of its own — facing:, rate:, fast: and the rest — and a field is written
      # the same way, so a field spelled like one of them is taken for the pool's word. Most of
      # them say so where they are checked. These three did not: a number for facing: stopped
      # the build inside the framework, and a rate: with no pictures to step, or a fast: that is
      # not a yes or a no, was accepted and no field made.
      def refuse_field_spelled_as_pool_word!(name, facing:, frames:, rate:, fast:)
        word = collections_from_arrays.key?(name) ? "a setting, not a field" : "a word of the pool"
        said = if !facing.nil? && !facing.is_a?(Hash)
                 "facing: #{facing.inspect}. facing: is #{word}. It gives a picture for each " \
                   "direction, like facing: { left: :walk_left, right: :walk_right }."
               elsif !rate.nil? && facing.nil? && frames.nil?
                 "rate: #{rate.inspect}, but no facing: or frames: pictures. rate: is #{word}. " \
                   "It says how many frames each of those pictures is shown."
               elsif ![true, false, nil].include?(fast)
                 "fast: #{fast.inspect}. fast: is #{word}, and it must be true or false."
               end
        return if said.nil?

        raise ArgumentError, "#{art_subject_words('pool', name)} got #{said} If you want a field, use a different name for it."
      end

      def validate_on_full!(name, policy)
        return if POOL_FULL_POLICIES.include?(policy)

        raise ArgumentError,
              "pool :#{name} got on_full: #{policy.inspect}. on_full must be one of " \
              "#{POOL_FULL_POLICIES.map(&:inspect).join(', ')}. :drop ignores a spawn when the pool is full. " \
              ":recycle_oldest reuses the longest-lived instance, so a new one always appears. :stop stops " \
              "the game."
      end

      # A pool whose instances draw themselves is a pool of hardware sprites, so it needs
      # a tiled screen and x/y position fields to place them by.
      def refuse_unspritable_pool!(name, fields)
        unless @screen_mode == :tiled
          if collections_from_arrays.key?(name)
            raise ArgumentError,
                  "#{pool_words(name, opening: true)} holds things that are `drawn_as` sprites. Sprites need a " \
                  "`screen :tiled`. To fix this, make the Array under one. Or remove `drawn_as` from the " \
                  "Struct, and draw each thing in a walk of the Array on a bitmap screen."
          end
          raise ArgumentError,
                "pool :#{name} draws its instances, so they are hardware sprites. Hardware sprites need a " \
                "`screen :tiled`. Declare the pool under one. Or give it no pictures and draw the pool " \
                "yourself in each on a bitmap screen."
        end
        missing = %i[x y] - fields.keys
        return if missing.empty?

        raise ArgumentError,
              "A pool that draws its instances needs x: and y: fields. They set the sprite position. " \
              "pool :#{name} is missing #{missing.map { |f| "#{f}:" }.join(' and ')}."
      end

      # Declare one hardware-sprite object for each thing that can be live at once. Each
      # shows a place in the order the things were spawned in, not a slot (see
      # Pool#stacked_list): it reads the position and picture copied for its place, so
      # present_objects draws the live things oldest in front and hides the sprites left
      # over. The active flag is scene-gated, so a pool declared in a scene only shows while
      # that scene is live.
      #
      # Which picture a thing shows comes out of the pool's own hidden slots the same way
      # its position does: the direction it faces and where it is in its cycle are
      # per-instance, so ten guards face ten ways and do not march in step.
      def setup_pool_art(pool, capacity, art, widths = {}, fast = nil)
        (@spriteful_pools ||= []) << pool
        pool.scene_gate = @current_scene_gate
        setup_pool_stacking(pool, capacity, widths, fast)
        capacity.times do |place|
          rank = pool.rank_at_place(place)
          name = pool.object_name(place)
          node = Build.object(name, poses: art.poses, pose: pool.pose_node(rank),
                                    x: pool.stacked_at(:x, rank), y: pool.stacked_at(:y, rank),
                                    active: gated_by_scene(pool.rank_taken(rank)),
                                    scene: declaring_scene, declared: pool.name)
          record(node)
          pool.stacked_objects << node
          @sprite_objects << name
        end
        register_pool_animation(pool, capacity, art) if art.animates?
      end

      # Make the lists a pool's things are copied into each frame (see #pool_stacking_lists).
      # Every entry exists from the start, so each can be written by its index. The colours
      # join them only if the pool is ever told to draw with others (see
      # #make_pool_recolorable).
      def setup_pool_stacking(pool, capacity, widths, fast)
        [pool.stacked_var, pool.stacking_cursor_var, pool.stacking_index_var].each { |var| ensure_var(var) }
        ensure_var(pool.draw_order_built_var) if pool.read_through_order?
        pool_stacking_lists(pool, widths).each do |list, width|
          at_boot(Build.list_new(list, capacity, width: width, fast: fast, full_of: 0))
        end
        at_boot(Build.set(pool.stacked_var, Build.int(0)))
        pool.draw_order_stale_nodes.each { |node| at_boot(node) }
      end

      # Copy each drawing pool into its drawing order in the gap before every frame, last of
      # everything that runs there and just before the sprites are drawn — so a thing a
      # `once_a_frame` body spawned, moved or removed in that same gap is drawn as it now is.
      #
      # Each pool's copy is a routine of its own rather than statements in the game loop: the
      # game loop's body is the first thing kept in the console's quick memory, and a routine
      # is placed by how much of a frame it takes like any other.
      #
      # Called before the passes that put the game's own per-frame work at the boundary, since
      # each of those inserts straight after the wait and so lands in front of this.
      def finalize_pool_stacking
        pools = @spriteful_pools || []
        return if pools.empty? || @frame_boundaries.empty?

        pools.each do |pool|
          @functions[pool.stacking_routine] = proc {}
          push_container(Build.func(pool.stacking_routine)) { pool.stacking_nodes.each { |node| record(node) } }
        end
        @frame_boundaries.each do |wait_node|
          container = wait_node.parent
          at = container&.children&.index(wait_node)
          next unless at

          pools.reverse_each do |pool|
            node = call_stacking_while_shown(pool)
            container.children.insert(at + 1, node)
            node.parent = container
          end
        end
      end

      # The call that puts +pool+ in order — asked only while its scene is up, for a pool
      # declared in one. Its things are shown only then, so on any other scene's frames the
      # copy would be work nobody sees. The scene is asked in the same gap the things are
      # drawn in, so a scene's first frame is put in order and drawn alike.
      def call_stacking_while_shown(pool) = while_scene_up(pool.scene_gate, Build.call(pool.stacking_routine))

      # The pool's rhythm is shared and its place in the cycle is not, which is what makes
      # this cheap enough to put on every frame. One counter for the whole pool decides
      # WHEN a step happens; each instance keeps its own frame, so an instance spawned
      # later is at a different point in the same cycle and the pool does not pulse as one.
      #
      # So a frame that is not a step costs one compare, and a step costs a walk of the
      # slots — a rate of six makes that one walk in six.
      def register_pool_animation(pool, capacity, art)
        index = pool.part_name(:anim)
        ensure_var(index)
        # A fresh node per use: an IR node belongs to one parent, so the same read cannot
        # be handed to two statements.
        frame = -> { Build.list_get(pool.frame_list, Build.var_ref(index)) }
        # ...and the whole step is built again for each frame boundary it goes at, for the
        # same reason (see ControlFlow#finalize_animation_steps).
        step = lambda do
          wrap = Build.if_(Build.binop(:>=, frame.call, Build.int(art.cycle_length)),
                           Build.list_set(pool.frame_list, Build.var_ref(index), Build.int(0)))
          Build.repeat(Build.int(capacity), index,
                       Build.list_set(pool.frame_list, Build.var_ref(index),
                                      Build.binop(:+, frame.call, Build.int(1))),
                       wrap)
        end
        @pool_animations << { tick: pool.tick_var, rate: art.rate, step: step }
      end

      # Create the backing lists once at boot — not where `pool` is written, so a pool
      # declared inside a scene is still set up once rather than re-created every frame —
      # and fill every slot so each field is randomly addressable from the start.
      def setup_pool_storage(pool, capacity, fields, widths = {}, fast = nil)
        fields.each { |field, default| check_width_holds_fractions!(pool.name, field, default, widths.fetch(field, :word)) }
        starts = pool_list_starts(pool)
        pool_lists(pool, fields, widths).each do |list, width|
          at_boot(Build.list_new(list, capacity, width: width, fast: fast, full_of: starts[list]))
        end
        if pool.art&.animates?
          ensure_var(pool.tick_var)
          at_boot(Build.set(pool.tick_var, Build.int(0)))
        end
        [pool.count_var, pool.head_var, pool.tail_var, pool.walking_var].each do |var|
          ensure_var(var)
          at_boot(Build.set(var, Build.int(pool.power_on_value(var))))
        end
        pool.chain_scratch_vars.each { |var| ensure_var(var) }
        at_boot(build_pool_fill(pool, capacity))
      end

      public

      # The routine +name+, made from the statements the block gives the first time it is asked
      # for, and left as it is after. Pool#declare_sort makes one for each line that sorts.
      #
      # The statements are made when the routine's body is built, at the end of the build, so a
      # routine taken back before then (#forget_routine) never makes them.
      def declare_routine_once(name, &statements) # :nodoc:
        return if @functions.key?(name)

        builder = self
        func(name) { statements.call.each { |node| builder.record_statement(node) } } # rubocop:disable Performance/RedundantBlockCall
      end

      # Takes back the routine +name+, declared by #declare_routine_once and called by nothing now.
      def forget_routine(name) # :nodoc:
        @functions.delete(name)
        @routine_screens&.delete(name)
      end

      # The list Pool#declare_sort gathers +pool+'s live slots into, and the two variables it works
      # in, made the first time any line sorts the pool. A slot is below the capacity, so the list
      # is as narrow as that allows.
      def declare_pool_sort_storage(pool) # :nodoc:
        return unless (@pools_with_sort_storage ||= Set.new).add?(pool.name)

        capacity = pool.capacity
        width = if capacity <= 128 then :byte
                elsif capacity <= 32_768 then :half
                else :word
                end
        at_boot(Build.list_new(pool.sort_list, capacity, width: width, fast: pool.fast))
        [pool.sort_slot_var, pool.sort_index_var].each { |var| ensure_var(var) }
      end

      # The pool as power-on leaves it, as statements run where they are recorded: every list
      # of it emptied and filled again the way #setup_pool_storage fills it, and its counters
      # back at nought. A save_data record's `reset` runs this for a pool it keeps, since
      # emptying a pool's lists the way a kept list is emptied would leave it with no slots.
      # +list_declarations+ is the line that declares each list, by name, from a caller that has
      # gathered them all (Parts#list_declarations_by_name); any other list is looked up.
      # Hook behind a `save_data` record's `reset` of a kept pool, documented on `save_data`.
      def pool_refill_nodes(pool, list_declarations = {})  # :nodoc:
        lists, vars = pool.saved_lists_and_vars
        index = pool.part_name(:refill)
        ensure_var(index)
        # A list made full of one value is made full again, the way power-on made it; the rest
        # are emptied, and the free stack filled again a slot at a time.
        refilled = lists.map do |list|
          made = list_declarations[list] || declared_list_node(list)
          if made.full_of
            Build.list_new_like(made)
          else
            Build.repeat(Build.list_len(list), index, Build.list_drop(list, from: :back))
          end
        end
        [*refilled, build_pool_fill(pool, pool.capacity),
         *vars.map { |var| Build.set(var, Build.int(pool.power_on_value(var))) }, *pool.draw_order_stale_nodes]
      end

      private

      # How wide a slot number has to be for a pool of this size — the free stack and the
      # chain hold one per entry, and the largest is one less than the capacity. A narrow
      # slot reads back below nothing past half its range (a byte holds -128 to 127), and the
      # chain also holds -1 for "no slot", so a byte serves a pool of up to 128.
      def slot_width(capacity)
        return :byte if capacity <= 128
        return :half if capacity <= 32_768

        :word
      end

      # A boot loop that pushes each slot's own index onto the free stack, so every slot starts
      # free. The pool's other lists are made full as they are declared (see
      # #pool_list_starts), so every index of them is there to read from the start.
      def build_pool_fill(pool, capacity)
        index = pool.part_name(:fill)
        ensure_var(index)
        Build.repeat(Build.int(capacity), index, Build.list_push(pool.free_list, Build.var_ref(index)))
      end
    end
  end
end
