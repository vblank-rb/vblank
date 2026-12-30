# frozen_string_literal: true

module VBlank
  module IR
    # A run of moved shapes (IR::RunSharing), drawn together where the run ends. Written once as
    # statements every target runs, so every console draws a run in the same order.
    #
    # Where a shape of a run is drawn, only what it takes to draw it later is kept: the viewer
    # moved into its arrows, the window it is held to, its ball (middle and radius), and a copy of
    # any picture slots, point lights or list of faces the game changes. Drawing the run:
    #
    # - Shapes whose balls touch, directly or through others, make one group, held in the ball
    #   round theirs; a group's ball takes in any ball it touches in turn.
    # - The groups and the shapes alone, whose balls now touch no other, are drawn farthest first
    #   by the distance from the eye to the middle, squared, less the radius squared (the power of
    #   the eye with respect to the ball). Two balls apart lie on two sides of the plane of equal
    #   power (their radical plane), and the eye sees the ball on its own side in front, so this is
    #   a right order for every pair.
    # - A shape alone draws its faces in the order written, as a shape drawn by itself does.
    # - A group's faces are turned and kept, sorted by the slot of their depth (IR::DepthSlots),
    #   farthest first, faces in one slot in the order kept, and filled.
    class PlaceRun
      # A way faces of a run are filled: their place's pictures, its shading where they are lit,
      # how far apart a row's pictures are put in perspective, and the fog they fade into, or nil.
      Fill = Data.define(:pictures, :shading, :perspective, :fog)

      # One line's way of drawing its shapes in a run: +fill+ a Fill, +restore+ the statements
      # setting its drawing up again as kept, +draw+ those filling its faces as they are turned,
      # +keep+ those turning and keeping them.
      Kind = Data.define(:fill, :restore, :draw, :keep)

      # The most corners a face of a place can have once cut at the near limit: four, and each
      # of its edges can cross the limit once, which leaves at most six.
      MOST_KEPT_CORNERS = 6
      CORNER_NUMBERS = Nodes::FillFace::CORNER_NUMBERS
      KEPT_WORDS_PER_FACE = MOST_KEPT_CORNERS * CORNER_NUMBERS

      # The lowerings that draw a part of a run their own way, each routine of the run => the
      # lowering's name => why. A test holds them to this list.
      OWN_WAYS = Ractor.make_shareable(
        {
          order: {
            "PS1" => "Written for the processor (PS1::Runtime::PlaceOrder), the numbers a loop works with held " \
                     "in registers and each ball's four numbers together. The shared statements load, check and " \
                     "store a variable or a list slot at every step, each load from main RAM, and ordering the " \
                     "shapes then costs most of a frame for a few dozen."
          },
          send_faces: {
            "PS1" => "The maths chip turns a group's shapes (PS1::Runtime::PlaceLoop) and each face's command is " \
                     "linked into a list for its depth's slot and sent by the DMA (PS1::Runtime::PlaceKept). The " \
                     "shared routine keeps each face's corners, sorts the slots and fills them by the processor, " \
                     "which takes several times the frames for a group."
          }
        }
      )

      # The two passes of the sort over a face's slot (IR::DepthSlots): its low bits, then its
      # high.
      LOW_BITS = 6
      LOW_DIGITS = 1 << LOW_BITS
      HIGH_DIGITS = DepthSlots::COUNT >> LOW_BITS

      # The digits a ball's key is sorted by, 8 bits a pass, lowest first.
      KEY_BITS = 8
      KEY_DIGITS = 1 << KEY_BITS
      KEY_PASSES = 4
      # A ball's left edge is made a number from nought two digits long, and every edge is
      # nearer than NO_EDGE.
      EDGE_BIAS = 1 << 14
      EDGE_PASSES = 2
      NO_EDGE = 1 << 30
      # The most shapes whose balls are sorted by insertion, which costs little for a few; more are
      # sorted a digit at a time.
      MOST_INSERTION_SORTED = 64
      # What a ball's key is counted down from, so that the farthest ball's is smallest and every
      # key is more than nought.
      KEY_BIAS = 1 << 30

      # The most a middle's distance from the eye along an arrow, or a radius, is once scaled, so
      # that a sum of three squares fits a number: 12 bits.
      SCALED_REACH = 4095
      # The most a group's radius grows to: past it the sum of two radii squared would not fit.
      MOST_GROUP_RADIUS = 23_000
      # One in the scale the distances are multiplied by, 30 bits of fraction.
      SCALE_ONE = 1 << 30

      FACE_LISTS = { keys: :half, pictures: :half, face_things: :half, face_corners: :byte, starts: :word,
                     order: :half, by_low: :half }.freeze
      THING_LISTS = { fills: :byte, lines: :half, left: :half, top: :half, right: :half, bottom: :half,
                      middle_x: :word, middle_y: :word, middle_z: :word, radius: :word,
                      ball_x: :word, ball_y: :word, ball_z: :word, ball_radius: :word, ball_keys: :word,
                      parent: :half, alone: :byte, owner: :half, rank: :half, thing_order: :half,
                      group_order: :half, spare: :half, snapshot_at: :word }.freeze
      EDGES = %i[left top right bottom].freeze
      AXES = %i[x y z].freeze
      VARIABLES = %i[count things viewer top_word slot scratch depth at face thing fill corners_here start word
                     digit position held eye_x eye_y eye_z base_x base_y base_z size scale
                     current again other live first group_end done members listed
                     active kept expired lo dx dy dz across reach big small grown middled stored snapshot_top].freeze

      # +faces+ and +things+ are the most a run holds; +viewer_parts+ how many numbers a viewer
      # is; +snapshot+ the most words a shape's copied lists take; and +light_parts+ how many
      # numbers of light are kept with a shape whose sides are set as it is drawn.
      def initialize(faces:, things:, viewer_parts:, snapshot: 0, light_parts: 0)
        @faces = faces
        @things = things
        @viewer_parts = viewer_parts
        @snapshot = snapshot
        @light_parts = light_parts
        @roomy_lists = [*FACE_LISTS.keys, :corners, :snapshots, :lights].map { name(_1) }
      end

      def self.name_of(part) = Messages::MadeNames.make(:run_part, part: part)

      # The routine that draws a run.
      def self.draw_routine = name_of(:draw)

      # The routine that keeps a shape the +number+th way.
      def self.record_routine(number) = name_of(:"record_#{number}")

      # The routine that puts a run's shapes in the order they are drawn in (#order_statements). A
      # target can take it over (OWN_WAYS), giving the same order and groups.
      def self.order_routine = name_of(:order)

      # The routines the run's drawing hands a shape to: one draws it whole, one keeps its faces
      # to be sorted with others', and one then draws the faces kept (#draw_statements). A target
      # that draws places its own way takes the last two over (PS1::PlaceFaces#sends_faces?).
      def self.draw_thing_routine = name_of(:draw_thing)
      def self.keep_thing_routine = name_of(:keep_thing)
      def self.send_faces_routine = name_of(:send_faces)

      # The routine run before a line drawn for the +number+th viewer (#viewer_statements).
      def self.viewer_routine(number) = name_of(:"viewer_#{number}")

      # Each list a run is kept in: [name, items, width].
      def lists
        FACE_LISTS.map { |part, width| [name(part), @faces, width] } +
          THING_LISTS.map { |part, width| [name(part), @things, width] } +
          [[name(:viewers), @things * @viewer_parts, :word],
           [name(:corners), @faces * KEPT_WORDS_PER_FACE, :word],
           [name(:digits), [LOW_DIGITS, HIGH_DIGITS, KEY_DIGITS, @things].max, :half],
           [filled_list, Nodes::FillFace::MOST_CORNERS * CORNER_NUMBERS, :word]] +
          snapshot_lists + light_lists
      end

      def variables = VARIABLES.map { |part| name(part) }

      # Whether the list +list+ is kept in slow memory: what grows with the faces a run can hold,
      # which would push code out of quick memory.
      def roomy?(list) = @roomy_lists.include?(list)

      # The list each face's corners are copied to for its fill. It is named as a place's corner
      # list is, "corners", so a lowering that keeps a place's corners where its fill reads them
      # keeps these there too.
      def filled_list = name(:filled_corners)

      def depth_name = name(:depth)

      # The kept viewer's +part+th number of the shape being drawn.
      def kept_viewer(part) = item(:viewers, Build.binop(:+, Build.binop(:*, var(:thing), @viewer_parts), part))

      # The kept light's +part+th number of the shape being drawn.
      def kept_light(part) = item(:lights, Build.binop(:+, Build.binop(:*, var(:thing), @light_parts), part))

      # The kept window's +edge+ of the shape being drawn.
      def kept_clip(edge) = item(edge, var(:thing))

      # A run is one viewer's, since shapes are sorted by their distance from one eye. So before a
      # line of the +number+th viewer, a run another viewer's line filled is drawn. (That the
      # viewer moved between two lines is found as the game is built, IR::RunSharing.)
      def viewer_statements(number)
        [Build.if_(Build.binop(:!=, var(:viewer), number),
                   Build.call(self.class.draw_routine),
                   Build.set(name(:viewer), Build.int(number)))]
      end

      # A shape joining the run at its line, the +line+th of the run's lines, filled the way
      # numbered +fill+: the +viewer+ (values) its drawing was handed, the window +edges+ (values,
      # left, top, right and bottom), its ball's +middle+ (three values) and +radius+ (a value),
      # the +eye+ the shapes are seen from (three values), the lists to copy, +copied+ (names),
      # and the numbers of +light+ to keep (values).
      def record_statements(line:, fill:, viewer:, edges:, middle:, radius:, eye:, copied:, light: [])
        here = var(:things)
        first = Build.if_(Build.binop(:==, here, 0),
                          *AXES.zip(eye).map { |axis, value| Build.set(name(:"eye_#{axis}"), value) },
                          Build.set(name(:snapshot_top), 0))
        [first,
         set_item(:fills, here, Build.int(fill)),
         set_item(:lines, here, Build.int(line)),
         *viewer.each_with_index.map do |value, part|
           Build.list_set(name(:viewers), Build.binop(:+, Build.binop(:*, here, @viewer_parts), part), value)
         end,
         *EDGES.zip(edges).map { |edge, value| set_item(edge, here, value) },
         *AXES.zip(middle).map { |axis, value| set_item(:"middle_#{axis}", here, value) },
         set_item(:radius, here, radius),
         set_item(:snapshot_at, here, var(:snapshot_top)),
         *light.each_with_index.map do |value, part|
           Build.list_set(name(:lights), Build.binop(:+, Build.binop(:*, here, @light_parts), part), value)
         end,
         *copied.flat_map { |list| copy_statements(list) },
         Build.add(name(:things), 1)]
      end

      # A face of the shape whose faces are being kept, to be drawn with +picture+, its +count+
      # corners in the list +corners+, its depth in the depth variable.
      def keep_statements(picture:, count:, corners:)
        [*DepthSlots.statements(var(:depth), slot: name(:slot), scratch: name(:scratch)),
         set_item(:keys, var(:count), var(:slot)),
         set_item(:pictures, var(:count), picture),
         set_item(:face_things, var(:count), var(:thing)),
         set_item(:face_corners, var(:count), count),
         set_item(:starts, var(:count), var(:top_word)),
         Build.set(name(:held), Build.binop(:*, count, CORNER_NUMBERS)),
         Build.repeat(var(:held), name(:word),
                      set_item(:corners, Build.binop(:+, var(:top_word), var(:word)), Build.list_get(corners, var(:word)))),
         Build.add(name(:top_word), var(:held)),
         Build.add(name(:count), 1)]
      end

      # The statements of the routine that draws the run and empties it.
      def draw_statements
        ordered = Build.if_(Build.binop(:>, var(:things), 1), Build.call(self.class.order_routine))
        ordered.else = Build.else_(set_item(:owner, Build.int(0), 0), set_item(:thing_order, Build.int(0), 0))
        [Build.if_(Build.binop(:>, var(:things), 0),
                   ordered,
                   *group_statements,
                   Build.set(name(:things), 0))]
      end

      # The routines the run's drawing calls, each name => its statements. +kinds+ are its lines'
      # ways of drawing, by number, and +fills+ the ways faces are filled, by number.
      def routines(kinds, fills)
        { self.class.order_routine => order_statements,
          self.class.draw_thing_routine => each_kind(kinds) { |kind| kind.restore + kind.draw },
          self.class.keep_thing_routine => each_kind(kinds) { |kind| kind.restore + kind.keep },
          self.class.send_faces_routine => [*sort_face_statements,
                                            Build.repeat(var(:count), name(:at), *face_statements(fills))] }
      end

      # The shapes put in the order they are drawn in, thing_order: their balls scaled, those that
      # touch made one group, the groups sorted farthest first and the shapes of each kept
      # together in the order written.
      def order_statements
        [*measure_statements, *scale_statements, *group_balls_statements, *owner_statements,
         *rank_statements, *order_things_statements]
      end

      # Where the shape being drawn has its copy of the next list: read from the variable stored,
      # moved on past it.
      def copy_start_statements = [Build.set(name(:stored), item(:snapshot_at, var(:thing)))]

      # The next list of the shape's copies put into the list +list+, one the run's drawing reads
      # in place of the game's own, with room for +most+ items.
      #
      # A list that holds +most+ items for good (+full+) is written in place, so each item stays
      # where a drawing looks for it: the PlayStation draws a shape lit by point lights its fast
      # way only where no line adds to or takes from their list. Any other list is emptied first,
      # so it holds as many as the copy does: a drawing goes through a list of faces to its length.
      def restore_statements(list, most, full:)
        stored = var(:stored)
        length = item(:snapshots, stored)
        copied = item(:snapshots, Build.binop(:+, stored, Build.binop(:+, var(:word), 1)))
        emptied = full ? [] : [Build.list_new(list, most, empties: true)]
        put = full ? Build.list_set(list, var(:word), copied) : Build.list_push(list, copied)
        [*emptied,
         Build.repeat(length, name(:word), put),
         Build.add(name(:stored), Build.binop(:+, item(:snapshots, stored), 1))]
      end

      private

      def light_lists
        return [] if @light_parts.zero?

        [[name(:lights), @things * @light_parts, :word]]
      end

      def snapshot_lists
        return [] if @snapshot.zero?

        [[name(:snapshots), @things * @snapshot, :word]]
      end

      # The list +list+ copied to the snapshots, its length first.
      def copy_statements(list)
        top = var(:snapshot_top)
        [set_item(:snapshots, top, Build.list_len(list)),
         Build.repeat(Build.list_len(list), name(:word),
                      set_item(:snapshots, Build.binop(:+, top, Build.binop(:+, var(:word), 1)),
                               Build.list_get(list, var(:word)))),
         Build.add(name(:snapshot_top), Build.binop(:+, Build.list_len(list), 1))]
      end

      private

      # Every shape, or every group, drawn in turn, in the order of thing_order.
      def group_statements
        owner_of = ->(at) { item(:owner, item(:thing_order, at)) }
        more = Build.if_(Build.binop(:==, owner_of.call(var(:group_end)), owner_of.call(var(:first))),
                         Build.add(name(:group_end), 1))
        more.else = Build.else_(Build.set(name(:done), 1))
        inside = Build.if_(Build.binop(:<, var(:group_end), var(:things)), more)
        inside.else = Build.else_(Build.set(name(:done), 1))

        single = Build.if_(Build.binop(:==, var(:members), 1),
                           Build.set(name(:thing), item(:thing_order, var(:first))),
                           Build.call(self.class.draw_thing_routine))
        single.else = Build.else_(
          Build.set(name(:count), 0),
          Build.set(name(:top_word), 0),
          Build.repeat(var(:members), name(:position),
                       Build.set(name(:thing), item(:thing_order, Build.binop(:+, var(:first), var(:position)))),
                       Build.call(self.class.keep_thing_routine)),
          Build.call(self.class.send_faces_routine)
        )

        [Build.set(name(:first), 0),
         Build.repeat(var(:things), name(:current),
                      Build.set(name(:group_end), Build.binop(:+, var(:first), 1)),
                      Build.set(name(:done), 0),
                      Build.repeat(var(:things), name(:at), inside, stop_when: Build.binop(:==, var(:done), 1)),
                      Build.set(name(:members), Build.binop(:-, var(:group_end), var(:first))),
                      single,
                      Build.set(name(:first), var(:group_end)),
                      stop_when: Build.binop(:>=, var(:first), var(:things)))]
      end

      def each_kind(kinds)
        line = item(:lines, var(:thing))
        return yield(kinds.first) if kinds.length == 1

        kinds.each_with_index.map { |kind, number| Build.if_(Build.binop(:==, line, number), *yield(kind)) }
      end

      # The farthest a middle or the eye stands from the first shape's middle along an arrow, or
      # the greatest radius.
      def measure_statements
        grow = lambda do |value|
          [Build.set(name(:across), value),
           Build.if_(Build.binop(:>, var(:across), var(:size)), Build.set(name(:size), var(:across)))]
        end
        [*AXES.map { |axis| Build.set(name(:"base_#{axis}"), item(:"middle_#{axis}", Build.int(0))) },
         Build.set(name(:size), 0),
         *AXES.flat_map { |axis| grow.call(Build.absolute(Build.binop(:-, var(:"eye_#{axis}"), var(:"base_#{axis}")))) },
         Build.repeat(var(:things), name(:at),
                      *AXES.flat_map do |axis|
                        grow.call(Build.absolute(Build.binop(:-, item(:"middle_#{axis}", var(:at)), var(:"base_#{axis}"))))
                      end,
                      *grow.call(item(:radius, var(:at))))]
      end

      # Every distance from the first shape's middle, and every radius, halved until the farthest
      # fits (SCALED_REACH), each radius then 2 more for what the halving rounds off.
      def scale_statements
        halve = Build.set(name(:scale), Build.shift_right(var(:scale), 1))
        scaled = ->(value) { Build.mul_fix(value, var(:scale), 30) }
        from_base = ->(value, axis) { scaled.call(Build.binop(:-, value, var(:"base_#{axis}"))) }
        [Build.set(name(:scale), SCALE_ONE),
         Build.repeat(Build.int(30), name(:at), halve,
                      stop_when: Build.binop(:<=, scaled.call(var(:size)), SCALED_REACH)),
         *AXES.map { |axis| Build.set(name(:"eye_#{axis}"), from_base.call(var(:"eye_#{axis}"), axis)) },
         Build.repeat(var(:things), name(:at),
                      *AXES.map { |axis| set_item(:"ball_#{axis}", var(:at), from_base.call(item(:"middle_#{axis}", var(:at)), axis)) },
                      set_item(:ball_radius, var(:at), Build.binop(:+, scaled.call(item(:radius, var(:at))), 2)))]
      end

      # Balls joined into groups until no two groups' balls touch. The balls are taken in order of
      # their left edges and each is tested against the groups that still reach as far right as
      # its own left edge, so things spread across the view are each tested against few. A group
      # that grows back past one that had dropped out is tested against every ball before it.
      def group_balls_statements
        [*left_edge_order_statements,
         Build.set(name(:active), 0),
         Build.set(name(:expired), -NO_EDGE),
         Build.repeat(var(:things), name(:position),
                      Build.set(name(:current), item(:group_order, var(:position))),
                      set_item(:alone, var(:current), 1),
                      set_item(:parent, var(:current), var(:current)),
                      *drop_passed_groups_statements,
                      *join_current_statements,
                      set_item(:spare, var(:active), var(:current)),
                      Build.add(name(:active), 1))]
      end

      # The balls' numbers put in group_order by their left edges, smallest first.
      def left_edge_order_statements
        ball = var(:at)
        keys = Build.repeat(var(:things), name(:at),
                            set_item(:ball_keys, ball, Build.binop(:+, left_edge(ball), EDGE_BIAS)),
                            set_item(:group_order, ball, ball))
        [keys, Build.set(name(:live), var(:things)), *sorted_by_key_statements(EDGE_PASSES)]
      end

      # The groups that reach no farther right than the current ball's left edge leave the ones it
      # is tested against, the farthest right any of them reached kept.
      def drop_passed_groups_statements
        other = var(:other)
        keep = Build.if_(Build.binop(:>=, var(:reach), var(:lo)),
                         set_item(:spare, var(:kept), other),
                         Build.add(name(:kept), 1))
        keep.else = Build.else_(Build.if_(Build.binop(:>, var(:reach), var(:expired)),
                                          Build.set(name(:expired), var(:reach))))
        [Build.set(name(:lo), left_edge(var(:current))),
         Build.set(name(:kept), 0),
         Build.repeat(var(:active), name(:at),
                      Build.set(name(:other), item(:spare, var(:at))),
                      Build.if_(Build.binop(:==, item(:alone, other), 1),
                                Build.set(name(:reach), Build.binop(:+, item(:ball_x, other), item(:ball_radius, other))),
                                keep)),
         Build.set(name(:active), var(:kept))]
      end

      # The current ball takes in every group it touches, over again while the grown ball takes in
      # another. Where it has grown back to where a group dropped out reached, every ball before it
      # is tested again.
      def join_current_statements
        other = var(:other)
        restore = Build.if_(Build.binop(:==, item(:alone, other), 1),
                            set_item(:spare, var(:active), other),
                            Build.add(name(:active), 1))
        all_again = Build.if_(Build.binop(:<=, left_edge(var(:current)), var(:expired)),
                              Build.set(name(:active), 0),
                              Build.set(name(:expired), -NO_EDGE),
                              Build.repeat(var(:position), name(:at),
                                           Build.set(name(:other), item(:group_order, var(:at))),
                                           restore))
        [Build.set(name(:again), 1),
         Build.repeat(var(:things), name(:word),
                      Build.set(name(:again), 0),
                      all_again,
                      Build.repeat(var(:active), name(:at),
                                   Build.set(name(:other), item(:spare, var(:at))),
                                   touching_statements),
                      stop_when: Build.binop(:==, var(:again), 0))]
      end

      def left_edge(ball) = Build.binop(:-, item(:ball_x, ball), item(:ball_radius, ball))

      # The group +other+ taken into the current ball where the two touch.
      def touching_statements
        other = var(:other)
        current = var(:current)
        apart = ->(axis) { Build.binop(:-, item(:"ball_#{axis}", other), item(:"ball_#{axis}", current)) }
        both = Build.binop(:+, item(:ball_radius, other), item(:ball_radius, current))
        within = Build.binop(:<=, sum_of_squares(%i[dx dy dz].map { var(_1) }),
                             Build.binop(:*, var(:across), var(:across)))
        Build.if_(Build.binop(:==, item(:alone, other), 1),
                  Build.set(name(:dx), apart.call(:x)),
                  Build.set(name(:across), both),
                  Build.if_(Build.binop(:<=, Build.absolute(var(:dx)), var(:across)),
                            Build.set(name(:dy), apart.call(:y)),
                            Build.set(name(:dz), apart.call(:z)),
                            Build.if_(within, *merge_statements)))
      end

      # The group +other+ taken into the ball of +current+: the smaller of two balls holding both
      # that cost no square root, the bigger one's grown to take the other in, or one about the
      # middle between them. The length between their middles is rounded up to its longest part and
      # half of the other two.
      def merge_statements
        current = var(:current)
        other = var(:other)
        parts = %i[dx dy dz].map { Build.absolute(var(_1)) }
        total = parts.reduce { |sum, part| Build.binop(:+, sum, part) }
        greater = ->(part, value) { Build.if_(Build.binop(:>, value, var(part)), Build.set(name(part), value)) }
        bigger = Build.if_(Build.binop(:>, var(:reach), item(:ball_radius, current)),
                           *AXES.map { |axis| set_item(:"ball_#{axis}", current, item(:"ball_#{axis}", other)) })
        halfway = AXES.map do |axis|
          sum = Build.binop(:+, item(:"ball_#{axis}", current), item(:"ball_#{axis}", other))
          set_item(:"ball_#{axis}", current, Build.shift_right(sum, 1))
        end
        chosen = Build.if_(Build.binop(:<=, var(:grown), var(:middled)), bigger, set_item(:ball_radius, current, var(:grown)))
        chosen.else = Build.else_(*halfway, set_item(:ball_radius, current, var(:middled)))
        [Build.set(name(:across), parts.first),
         greater.call(:across, parts[1]),
         greater.call(:across, parts[2]),
         Build.set(name(:across), Build.binop(:+, var(:across), Build.binop(:+, Build.shift_right(Build.binop(:-, total, var(:across)), 1), 1))),
         Build.set(name(:reach), item(:ball_radius, other)),
         Build.set(name(:big), item(:ball_radius, current)),
         greater.call(:big, var(:reach)),
         Build.set(name(:small), Build.binop(:-, Build.binop(:+, item(:ball_radius, current), var(:reach)), var(:big))),
         Build.set(name(:grown), Build.binop(:+, var(:across), var(:small))),
         greater.call(:grown, var(:big)),
         Build.set(name(:middled), Build.binop(:+, Build.shift_right(Build.binop(:+, var(:across), 1), 1), Build.binop(:+, var(:big), 1))),
         chosen,
         Build.if_(Build.binop(:>, item(:ball_radius, current), MOST_GROUP_RADIUS),
                   set_item(:ball_radius, current, MOST_GROUP_RADIUS)),
         set_item(:alone, other, 0),
         set_item(:parent, other, current),
         Build.set(name(:again), 1)]
      end

      # Each shape's group, named by the live ball its chain of parents ends at. A ball's parent
      # was taken after it (#group_balls_statements), so the shapes are named in the order their
      # balls were taken, from the last back, and each parent is named before its child.
      def owner_statements
        thing = var(:thing)
        kept = Build.if_(Build.binop(:==, item(:alone, thing), 1), set_item(:owner, thing, thing))
        kept.else = Build.else_(set_item(:owner, thing, item(:owner, item(:parent, thing))))
        [Build.repeat(var(:things), name(:at),
                      Build.set(name(:thing), item(:group_order, Build.binop(:-, Build.binop(:-, var(:things), 1), var(:at)))),
                      kept)]
      end

      # The live balls put in group_order by their keys, smallest first (the farthest), and each
      # given its rank there.
      def rank_statements
        t = var(:at)
        offsets = AXES.map { |axis| Build.binop(:-, item(:"ball_#{axis}", t), var(:"eye_#{axis}")) }
        power = Build.binop(:-, sum_of_squares(offsets), Build.binop(:*, item(:ball_radius, t), item(:ball_radius, t)))
        collect = Build.if_(Build.binop(:==, item(:alone, t), 1),
                            set_item(:ball_keys, t, Build.binop(:-, KEY_BIAS, power)),
                            set_item(:group_order, var(:live), t),
                            Build.add(name(:live), 1))
        [Build.set(name(:live), 0),
         Build.repeat(var(:things), name(:at), collect),
         *sorted_by_key_statements(KEY_PASSES),
         Build.repeat(var(:live), name(:at), set_item(:rank, item(:group_order, var(:at)), var(:at)))]
      end

      # The first +live+ balls in group_order put in order by their keys, smallest first: by
      # insertion where few, else a digit at a time over +passes+, an even number, so that they
      # end in group_order.
      def sorted_by_key_statements(passes)
        return insertion_statements if @things <= MOST_INSERTION_SORTED

        Array.new(passes) do |pass|
          taken = pass.even? ? :group_order : :spare
          into = pass.even? ? :spare : :group_order
          digit = lambda do |group|
            bits = Build.shift_right(item(:ball_keys, group), pass * KEY_BITS)
            Build.binop(:&, bits, KEY_DIGITS - 1)
          end
          sort_pass(var(:live), Build.int(KEY_DIGITS), into, ->(at) { item(taken, at) }, digit)
        end.flatten(1)
      end

      # The live balls in group_order put in order by their keys, smallest first, balls with the
      # same key in the order they were taken.
      def insertion_statements
        before = item(:group_order, Build.binop(:-, var(:position), 1))
        greater = Build.if_(Build.binop(:>, item(:ball_keys, before), var(:held)),
                            set_item(:group_order, var(:position), before),
                            Build.add(name(:position), -1))
        greater.else = Build.else_(Build.set(name(:done), 1))
        more = Build.if_(Build.binop(:>, var(:position), 0), greater)
        more.else = Build.else_(Build.set(name(:done), 1))
        [Build.repeat(var(:live), name(:at),
                      Build.set(name(:face), item(:group_order, var(:at))),
                      Build.set(name(:held), item(:ball_keys, var(:face))),
                      Build.set(name(:position), var(:at)),
                      Build.set(name(:done), 0),
                      Build.repeat(var(:live), name(:word), more, stop_when: Build.binop(:==, var(:done), 1)),
                      set_item(:group_order, var(:position), var(:face)))]
      end

      # The shapes in thing_order by their group's rank, those of a group in the order written.
      def order_things_statements
        digit = ->(thing) { item(:rank, item(:owner, thing)) }
        sort_pass(var(:things), var(:live), :thing_order, ->(at) { at }, digit)
      end

      # The faces' numbers put in order_list, the farthest slot first and faces of a slot in the
      # order kept: a sort by the slot's low bits, then by its high ones, each keeping the order of
      # numbers with the same digit. It costs the same for faces in any order, a few list reads and
      # writes a face.
      def sort_face_statements
        low = ->(face) { Build.binop(:-, LOW_DIGITS - 1, Build.binop(:&, item(:keys, face), LOW_DIGITS - 1)) }
        high = ->(face) { Build.binop(:-, HIGH_DIGITS - 1, Build.shift_right(item(:keys, face), LOW_BITS)) }
        [*sort_pass(var(:count), Build.int(LOW_DIGITS), :by_low, ->(at) { at }, low),
         *sort_pass(var(:count), Build.int(HIGH_DIGITS), :order, ->(at) { item(:by_low, at) }, high)]
      end

      # One pass: the +count+ numbers +taken+ gives one after another, put in the list +into+ by
      # the digit +digit_of+ each, of +digits+ digits.
      def sort_pass(count, digits, into, taken, digit_of)
        each = ->(*body) { Build.repeat(count, name(:word), *body) }
        number = -> { Build.set(name(:face), taken.call(var(:word))) }
        digit = -> { Build.set(name(:digit), digit_of.call(var(:face))) }
        [Build.list_fill(name(:digits), from: 0, count: digits, value: 0),
         each.call(number.call, digit.call, set_item(:digits, var(:digit), Build.binop(:+, item(:digits, var(:digit)), 1))),
         Build.set(name(:position), 0),
         Build.repeat(digits, name(:word),
                      Build.set(name(:held), item(:digits, var(:word))),
                      set_item(:digits, var(:word), var(:position)),
                      Build.add(name(:position), var(:held))),
         each.call(number.call, digit.call,
                   set_item(into, item(:digits, var(:digit)), var(:face)),
                   set_item(:digits, var(:digit), Build.binop(:+, item(:digits, var(:digit)), 1)))]
      end

      # One face of a group, the at-th drawn, filled.
      def face_statements(fills)
        copy = Build.repeat(var(:held), name(:word),
                            Build.list_set(filled_list, var(:word), item(:corners, Build.binop(:+, var(:start), var(:word)))))
        [Build.set(name(:face), item(:order, var(:at))),
         Build.set(name(:thing), item(:face_things, var(:face))),
         Build.set(name(:fill), item(:fills, var(:thing))),
         Build.set(name(:corners_here), item(:face_corners, var(:face))),
         Build.set(name(:start), item(:starts, var(:face))),
         Build.set(name(:held), Build.binop(:*, var(:corners_here), CORNER_NUMBERS)),
         copy,
         *fill_statements(fills)]
      end

      def fill_statements(fills)
        edges = EDGES.map { |edge| item(edge, var(:thing)) }
        filled = fills.map do |fill|
          Build.fill_face(fill.pictures, item(:pictures, var(:face)), filled_list, var(:corners_here), edges,
                          perspective: fill.perspective, shading: fill.shading, fog: fill.fog)
        end
        return filled if filled.length == 1

        filled.each_with_index.map { |statement, number| Build.if_(Build.binop(:==, var(:fill), number), statement) }
      end

      def sum_of_squares(values) = values.map { |value| Build.binop(:*, value, value) }.reduce { |sum, part| Build.binop(:+, sum, part) }

      def name(part) = self.class.name_of(part)
      def var(part) = Build.var_ref(name(part))
      def item(list, index) = Build.list_get(name(list), index)
      def set_item(list, index, value) = Build.list_set(name(list), index, value)
    end
  end
end
