# frozen_string_literal: true

module VBlank
  module DSL
    # The viewer of a place
    #
    # A viewer is the spot a place is seen from, and the way it faces. `viewer` hands one back,
    # and `draw_place` draws a place as it sees it.
    #
    # ```ruby
    # eye = viewer :eye, at: [0.0, 0.0, -4.0]
    # draw_place :cube, seen_by: eye
    # ```
    #
    # The way it faces is three arrows, each of length one and each square to the others: right,
    # up and ahead. A viewer that has not been turned faces along the place's own arrows: right
    # is x, up is y and ahead is z.
    #
    # The game moves and turns the viewer as it runs:
    #
    # ```ruby
    # eye.move :ahead, by: 0.05 if held(:a)    # along its own arrows
    # eye.turn :left, by: 2 if held(:left)     # in degrees
    # eye.turn :right, by: spin                # or degrees the game works out
    # eye.roll :right, by: 2 if held(:r)
    # eye.at 0.0, 0.0, -4.0                    # put it somewhere
    # eye.face right: [1, 0, 0], up: [0, 1, 0], ahead: [0, 0, 1]
    # ```
    #
    # A game that thinks of what to look at, not of angles, tells the viewer that:
    #
    # ```ruby
    # eye.look_at [0.0, 0.0, 0.0]                          # turn to it
    # eye.orbit :left, around: [0.0, 0.0, 0.0], by: 0.5    # circle it
    # eye.glide_to [0.0, 6.0, 7.0], looking_at: [0.0, 0.0, 0.0], frames: 60
    # ```
    #
    # Every turn keeps the arrows square and of length one, so a game can turn for as long as it
    # likes and the place never comes out stretched. #face takes the arrows as given.
    #--
    # The viewer is twelve variables (its spot, then its three arrows), each a fraction. Together
    # the three arrows are what graphics books call an orientation matrix. IR::ViewerMotion keeps a
    # turn's arrows square.
    #++
    class Viewer
      PARTS = IR::PlaceDrawing::VIEWER_PARTS # :nodoc:

      # How far from length one an arrow given to `facing:` may be, and how far from square to
      # the others.
      SLACK = 0.01 # :nodoc:

      BITS = Fraction::DEFAULT_BITS # :nodoc:

      def initialize(builder, name)
        @builder = builder
        @name = name
        @motion = IR::ViewerMotion.new(->(part) { variable(part) })
        @kept_variables = [] # What its circles and glides keep, of those the game asks for
      end

      # The viewer's name, as given to `viewer`.
      attr_reader :name

      # The variable that holds +part+ of this viewer (one of PARTS, or a scratch part of
      # IR::ViewerMotion::SCRATCH).
      def variable(part) = Messages::MadeNames.make(:viewer_part, viewer: @name, part: part) # :nodoc:

      # Every variable, in PARTS order.
      def variables = PARTS.map { |part| variable(part) } # :nodoc:

      # Every variable that holds where the viewer is and where it is going, which `start_over`
      # puts back.
      def state_variables = variables | @kept_variables # :nodoc:

      # The scratch variables a turn works in.
      def scratch_variables = IR::ViewerMotion::SCRATCH.map { |part| variable(part) } # :nodoc:

      # Where the viewer stands: three fractions, across, up and ahead.
      #
      # ```ruby
      # here = STONE if eye.spot[2] < BETWEEN
      # ```
      def spot = %i[x y z].map { |part| read(part) }

      # The viewer's right arrow: three fractions, across, up and ahead.
      def right_arrow = %i[right_x right_y right_z].map { |part| read(part) }

      # The viewer's up arrow: three fractions, across, up and ahead.
      def up_arrow = %i[up_x up_y up_z].map { |part| read(part) }

      # The viewer's ahead arrow, the way it looks: three fractions, across, up and ahead.
      def ahead_arrow = %i[ahead_x ahead_y ahead_z].map { |part| read(part) }

      # The way the viewer looks round the compass, in degrees: a fraction from 0 up to 360.
      #
      # 0 is along the place's own ahead. It grows as the viewer turns to its right, so `turn
      # :right, by: 90` adds 90, and going left round a spot (`orbit :left`) grows it too. Tipping
      # and rolling do not change it; tipped past straight up or down, the viewer looks back the way
      # it came. Within about a degree of straight up or down, its right arrow gives it: the
      # way it faced before it tipped, turned by its roll if it is rolled. It is given to the
      # nearest eighth of a degree.
      #
      # ```ruby
      # draw_text "NORTH", :center, 8, :white if eye.heading < 45 || eye.heading > 315
      # ```
      def heading
        @builder.record_statement(IR::Build.call(heading_read_routine))
        @headings_read = (@headings_read || 0) + 1
        kept_answer(:"heading_read#{@headings_read}", IR::Build.var_ref(variable(:faced)))
      end

      # The way the viewer faces, as `facing:` takes it: its right, up and ahead arrows.
      #
      # A game can keep a second viewer for a thing that moves, move and turn it with the
      # viewer's own words, and draw a shape standing where that viewer stands and facing its way.
      #
      # ```ruby
      # draw_place :robot, seen_by: eye, at: bot.spot, facing: bot.facing
      # ```
      def facing = { right: right_arrow, up: up_arrow, ahead: ahead_arrow }

      # The way the viewer faces with its tip and roll left out, as `facing:` takes it: its right,
      # up and ahead arrows, up being straight up.
      #
      # A flat picture drawn with it stands on its foot and turns only about its own trunk to face
      # the camera, as trees, people and signs do. A picture drawn with `facing: eye.facing` faces
      # the camera squarely instead, as sparks and smoke do. Looking straight up or down, a standing
      # picture faces the way #heading gives there.
      #
      # ```ruby
      # draw_place :tree, at: [3.0, 0.0, 5.0], seen_by: eye, facing: eye.upright_facing
      # ```
      #--
      # A level viewer's right arrow is the answer (IR::ViewerViews#upright_statements), so a game
      # pays for working the heading out only where its camera is rolled or was turned while tipped.
      #++
      def upright_facing
        @builder.record_statement(IR::Build.call(upright_routine))
        @uprights_read = (@uprights_read || 0) + 1
        sine = IR::Build.var_ref(variable(:sin_h))
        cosine = IR::Build.var_ref(variable(:cos_h))
        right_x, right_z, ahead_x, ahead_z = { right_x: cosine, right_z: IR::Build.neg(sine), ahead_x: sine, ahead_z: cosine }
                                             .map { |part, node| kept_answer(:"upright#{@uprights_read}_#{part}", node) }
        { right: [right_x, 0, right_z], up: [0, 1, 0], ahead: [ahead_x, 0, ahead_z] }
      end

      # Puts the viewer at a spot, and returns the viewer so calls chain.
      #
      # ```ruby
      # eye.at 0.0, 0.0, -4.0
      # ```
      #
      # * `x`, `y`, `z` - across, up and ahead: numbers, or values the game works out.
      def at(x, y, z)
        refuse_bad_numbers!("at", [x, y, z])
        %i[x y z].zip([x, y, z]).each { |part, number| store(part, number) }
        self
      end

      # Points the viewer along three arrows, taken as given, and returns the viewer.
      #
      # A game with a flight model of its own hands its arrows straight in. They are not squared
      # up, so they must already be of length one and square to each other.
      #
      # ```ruby
      # eye.face right: [1, 0, 0], up: [0, 1, 0], ahead: [0, 0, 1]
      # ```
      #
      # * `right:`, `up:`, `ahead:` - each three numbers, or values the game works out.
      def face(right:, up:, ahead:)
        { right: right, up: up, ahead: ahead }.each do |arrow, numbers|
          refuse_bad_numbers!("face #{arrow}:", numbers)
          %i[x y z].zip(numbers).each { |axis, number| store(:"#{arrow}_#{axis}", number) }
        end
        self
      end

      # Moves the viewer along its own arrows, and returns the viewer.
      #
      # ```ruby
      # eye.move :ahead, by: 0.05 if held(:a)
      # ```
      #
      # * `direction` - `:ahead`, `:back`, `:left`, `:right`, `:up` or `:down`.
      # * `by:` - how far, in wholes: a number, or a value the game works out, whole or a fraction.
      def move(direction, by:)
        refuse_unknown_direction!("move", direction, IR::ViewerMotion::MOVES.keys)
        @motion.moved(direction, fraction_node(by)).each { |statement| @builder.record_statement(statement) }
        self
      end

      # Turns the viewer by a number of degrees, and returns the viewer.
      #
      # `:up` tips it up and `:down` tips it down. The angle may be below 0 or past a whole turn.
      # A value the game works out may be whole or a fraction, and a fraction holds no more than
      # 32767 degrees either way.
      #
      # ```ruby
      # eye.turn :left, by: 2 if held(:left)
      # eye.turn :right, by: spin
      # ```
      #
      # * `direction` - `:left`, `:right`, `:up` or `:down`.
      # * `by:` - the degrees: a number, or a value the game works out.
      #--
      # A written angle's sine and cosine are settled while the game is built; a worked-out one
      # reads them from a table of sines in the cartridge.
      #++
      def turn(direction, by:)
        refuse_unknown_direction!("turn", direction, IR::ViewerMotion::TURNS.keys)
        record_turn(:turn, direction, by)
      end

      # Rolls the viewer round the way it faces, by a number of degrees, and returns the viewer.
      #
      # ```ruby
      # eye.roll :right, by: 2 if held(:r)
      # ```
      #
      # * `direction` - `:left` or `:right`.
      # * `by:` - the degrees, as #turn takes them.
      def roll(direction, by:)
        refuse_unknown_direction!("roll", direction, IR::ViewerMotion::ROLL_SIGNS.keys)
        record_turn(:roll, direction, by)
      end

      # Turns the viewer to look at a spot, with the horizon level, and returns the viewer.
      #
      # The viewer stays where it stands. A spot straight above or below it tips it straight up or
      # down, facing the same way round as before. A spot it stands on changes nothing.
      #
      # ```ruby
      # eye.look_at [0.0, 0.0, 0.0]      # the middle of the board
      # eye.look_at piece.spot           # a viewer's spot, or numbers the game keeps
      # ```
      #
      # * `spot` - across, up and ahead: three numbers or values, in an Array or one after another.
      #   The Array can be one that the game changes, or one of two that it picks between. It is
      #   read when the line runs.
      def look_at(*spot)
        record_spot("look_at", spot)
        @builder.record_statement(IR::Build.call(look_routine))
        self
      end

      # Circles the viewer round a spot, looking at it, and returns the viewer.
      #
      # Each time the line runs, the viewer goes `by:` degrees further round, at the same height and
      # as far out as it stands now, and turns to the spot with the horizon level. `:left` and
      # `:right` are the way the viewer goes. Straight above the spot, the view spins.
      #
      # ```ruby
      # eye.orbit :left, around: [0.0, 0.0, 0.0], by: 0.5    # a slow circle on a title screen
      # ```
      #
      # * `direction` - `:left` or `:right`.
      # * `around:` - the spot, as #look_at takes it.
      # * `by:` - the degrees: a number, or a value the game works out.
      #--
      # The angle, the distance and the height are kept from one time to the next
      # (IR::ViewerViews#circle_statements), so going round and round never drifts.
      #++
      def orbit(direction, around:, by:)
        refuse_unknown_direction!("orbit", direction, IR::ViewerViews::CIRCLE_SIGNS.keys)
        degrees = circle_degrees(direction, by)
        record_spot("orbit around:", [around])
        declare_kept(IR::ViewerViews::CIRCLE_STATE)
        store_node(:circle_by, degrees)
        @builder.record_statement(IR::Build.call(circle_routine))
        self
      end

      # Glides the viewer to another view over a number of frames, and returns the viewer.
      #
      # A view is where the viewer stands and what it looks at. The viewer goes round the spot it
      # looks at, the short way (to its left where both ways are as short). It eases away and
      # eases in, turns to the spot as it goes, and ends with the horizon level. Two things are
      # not smooth:
      #
      # * A rolled viewer (#roll) is level from the glide's first frame.
      # * From straight above the spot to straight below it, or back, there is no way round. The
      #   viewer goes through the spot, and the view turns over as it passes.
      #
      # ```ruby
      # eye.glide_to [0.0, 6.0, 7.0], looking_at: [0.0, 0.0, 0.0], frames: 60
      # unless eye.gliding?
      #   # it has arrived
      # end
      # ```
      #
      # Ask once, or on every pass: the same glide asked for again carries on, and once it has
      # arrived it stays. Asked for a different one, another length too, even half way, the viewer
      # goes on from where it is. A glide to the view the viewer already has does not run. A glide
      # moves the viewer every frame until it arrives. A game that moves or turns the viewer
      # itself meanwhile stops the glide there.
      #
      # A glide goes to a view that stays put: one that changes on every pass starts again on every
      # pass, and hardly moves. To follow a thing that moves, put the viewer there on each pass:
      #
      # ```ruby
      # eye.at x, 6.0, z - 7.0
      # eye.look_at [x, 0.0, z]
      # ```
      #
      # This board is seen from one side and then the other, two seconds each:
      #
      # ```ruby picture=loop frames=240
      # VBlank.game "TURN", consoles: %i[gba ps1] do
      #   screen :bitmap, tear_free: true
      #   image(:tan, "#" => rgb(27, 21, 12)) do
      #     "#"
      #   end
      #   image(:wood, "#" => rgb(14, 8, 4)) do
      #     "#"
      #   end
      #   image(:red, "#" => :red) { "#" }
      #   # the picture's corners, clockwise
      #   all = [[0, 0], [1, 0], [1, 1], [0, 1]]
      #   place :board do
      #     # five rows of five points
      #     at = Array.new(5) do |z|
      #       Array.new(5) do |x|
      #         point(x - 2.0, 0.0, z - 2.0)
      #       end
      #     end
      #     4.times do |z|
      #       4.times do |x|
      #         face at[z + 1][x], at[z + 1][x + 1],
      #              at[z][x + 1], at[z][x],
      #              picture: [:wood, :tan][
      #                (x + z) % 2],
      #              on_picture: all
      #       end
      #     end
      #     # a red mark on the first side
      #     mark = [[-0.8, -1.2], [-0.2, -1.2],
      #             [-0.2, -1.8], [-0.8, -1.8]]
      #     face(*mark.map { |x, z|
      #       point(x, 0.02, z)
      #     }, picture: :red, on_picture: all)
      #   end
      #   board = [0.0, 0.0, 0.0]
      #   eye = viewer :eye, at: [0.0, 3.0, -3.5]
      #   eye.look_at board
      #   frame = 0
      #   side = 3.5
      #   once_a_frame { frame += 1 }
      #   game_loop do
      #     if frame > 120
      #       frame -= 120
      #       side = -side
      #     end
      #     eye.glide_to [0.0, 3.0, side],
      #                  looking_at: board,
      #                  frames: 60
      #     clear_screen rgb(3, 4, 7)
      #     draw_place :board, seen_by: eye
      #   end
      # end
      # ```
      #
      # * `spot` - where to stand: across, up and ahead, as #look_at takes them.
      # * `looking_at:` - the spot to look at once there.
      # * `frames:` - how many frames it takes: a whole number, or a value the game works out.
      # * `duration:` - or how many seconds it takes.
      #--
      # The glide steps once a frame, as a fade does, so it takes its time however long a pass
      # takes. See IR::ViewerViews#glide_statements.
      #++
      def glide_to(*spot, looking_at: nil, frames: nil, duration: nil)
        length = glide_length(frames, duration)
        stand = spot_nodes("glide_to", spot)
        look = spot_nodes("glide_to looking_at:", [looking_at])
        declare_glide
        %i[x y z].zip(stand).each { |axis, node| store_node(:"glide_want_#{axis}", node) }
        IR::ViewerViews::SPOT.zip(look).each { |part, node| store_node(part, node) }
        store_node(:glide_length, length)
        @builder.record_statement(IR::Build.call(glide_routine))
        @builder.declare_viewer_frame_step(variable(:glide_step), views.glide_step_statements(face_routine, look_routine))
        self
      end

      # A test that holds while a glide of this viewer is on its way. It stops holding on the frame
      # the viewer arrives, or where the game stops the glide. A glide to the view the viewer
      # already has never makes it hold.
      #
      # ```ruby
      # draw_place :marker, seen_by: eye unless eye.gliding?
      # ```
      def gliding?
        declare_glide
        Value.new(@builder, IR::Build.var_ref(variable(:glide_running)), name: variable(:glide_running)) == 1
      end

      private

      def views
        @views ||= begin
          sines = @builder.declare_viewer_sines_with_scratch(parts_named(IR::ViewerViews::SCRATCH + IR::ViewerViews::SPOT))
          IR::ViewerViews.new(->(part) { variable(part) }, sines: sines, angles: @builder.viewer_angles)
        end
      end

      def parts_named(parts) = parts.map { |part| variable(part) }

      def declare_glide = declare_kept(IR::ViewerViews::GLIDE_STATE)

      # The variables of +parts+, which hold their numbers from one time to the next.
      def declare_kept(parts)
        names = parts_named(parts)
        @kept_variables |= names
        @builder.declare_viewer_variables(names)
      end

      # The routine made from +statements+ and named for the viewer's +part+, made the first time it
      # is asked for. Returns its name.
      def routine(part)
        name = variable(part)
        @routines ||= {}
        @routines[part] ||= @builder.declare_viewer_routine(name, yield) || true
        name
      end

      def face_routine = routine(:face) { views.facing_statements }

      def heading_now_routine = routine(:heading_now) { views.heading_now_statements }

      def look_routine = routine(:look) { views.look_statements(face_routine, heading_now_routine) }

      def heading_reading_routine
        routine(:heading_reading) { views.heading_now_statements(IR::ViewerViews::READING_NEAR_UPRIGHT) }
      end

      def heading_read_routine = routine(:heading_read) { views.heading_read_statements(heading_reading_routine) }

      def upright_routine = routine(:upright) { views.upright_statements(heading_reading_routine) }

      # A fraction read now and kept: +node+ put in a variable of its own, +part+, which each line
      # that reads has apart, so what one line read stands while the viewer turns on.
      def kept_answer(part, node)
        answer = variable(part)
        @builder.declare_viewer_variables([answer])
        @builder.record_statement(IR::Build.set(answer, node))
        Value.new(@builder, IR::Build.var_ref(answer), name: answer, fraction_bits: BITS)
      end

      def circle_routine = routine(:circle) { views.circle_statements(face_routine, heading_now_routine) }

      def glide_routine = routine(:glide) { views.glide_statements(heading_now_routine) }

      # +spot+ (three numbers or values, or one Array of them) put in the spot parts.
      def record_spot(verb, spot)
        nodes = spot_nodes(verb, spot)
        views
        IR::ViewerViews::SPOT.zip(nodes).each { |part, node| store_node(part, node) }
      end

      # The fraction nodes of the spot +verb+ was given, refused unless it is three numbers or
      # values within a place's reach.
      def spot_nodes(verb, spot)
        given = spot.length == 1 ? spot.first : spot
        refuse_viewer_as_spot!(verb, given)
        fits = given.is_a?(Array) && given.length == 3 &&
               given.all? { |n| n.is_a?(Value) || (n.is_a?(Numeric) && n.abs <= Place::FURTHEST) }
        unless fits
          raise ArgumentError, "eye.#{verb} was given #{Messages::PlainWords.words_for_given(given)}. A spot is " \
                               "three numbers, across, up and ahead, each from -#{Place::FURTHEST} to #{Place::FURTHEST}, or numbers the game " \
                               "keeps. To fix this, give [x, y, z]."
        end

        given.map { |number| self.class.fraction_node(number, "eye.#{verb}") }
      end

      def refuse_viewer_as_spot!(verb, given)
        return unless given.is_a?(Viewer)

        raise ArgumentError, "eye.#{verb} was given the viewer :#{given.name}. A spot is three numbers, across, up " \
                             "and ahead. To look at where that viewer stands, give its spot: the viewer's .spot."
      end

      # The degrees one step of a circle goes, a fraction node: a positive number goes to the
      # viewer's left.
      def circle_degrees(direction, degrees)
        sign = IR::ViewerViews::CIRCLE_SIGNS.fetch(direction)
        case degrees
        when Numeric then IR::Build.int(Fraction.scale((degrees * sign) % 360, BITS))
        when Value
          turn = if degrees.fraction_bits.nil?
                   IR::Build.binop(:*, IR::Build.binop(:%, degrees.node, 360), 1 << BITS)
                 else
                   IR::Build.binop(:%, fraction_node(degrees), IR::ViewerViews::WHOLE_TURN)
                 end
          sign.negative? ? IR::Build.neg(turn) : turn
        else
          raise ArgumentError, "eye.orbit was given by: #{degrees.inspect}. A circle goes round by a number of " \
                               "degrees. To fix this, give a number, like by: 1, or a number the game keeps."
        end
      end

      # The frames a glide takes, from `frames:` or `duration:`, as a whole number or a node.
      def glide_length(frames, duration)
        raise ArgumentError, "eye.glide_to takes frames: or duration:, not both. To fix this, give one." if frames && duration

        count = duration ? Effects::Packs::WalkLength.seconds_in_frames(duration, "a glide") : frames
        return Value.whole(count).node if count.is_a?(Value)
        if Whole.positive?(count)
          return IR::Build.int(count) if count <= IR::Int32::MAX

          raise ArgumentError, "eye.glide_to was given a length of #{count} frames. A glide takes at most " \
                               "#{IR::Int32::MAX} frames. To fix this, give a shorter length."
        end

        raise ArgumentError, "eye.glide_to needs frames: or duration:, a positive whole number of frames or a " \
                             "number of seconds. You gave #{Messages::PlainWords.words_for_given(frames || duration)}. " \
                             "To fix this, give a length like frames: 60."
      end

      def store_node(part, node) = @builder.record_statement(IR::Build.set(variable(part), node))

      def read(part) = Value.new(@builder, IR::Build.var_ref(variable(part)), name: variable(part), fraction_bits: BITS)

      # A written number is turned by its own sine and cosine, settled now; a value the game works
      # out reads them from the table of sines as the game runs.
      def record_turn(kind, direction, degrees)
        statements = case degrees
                     when Numeric then @motion.turned_by_number(kind, direction, degrees)
                     when Value
                       whole = degrees.fraction_bits.nil?
                       turn_node = whole ? degrees.node : fraction_node(degrees)
                       scratch = IR::ViewerMotion::TURN_SCRATCH.map { |part| variable(part) }
                       sines = @builder.declare_viewer_sines_with_scratch(scratch)
                       @motion.turned_by_value(kind, direction, turn_node, sines, whole: whole)
                     else
                       raise ArgumentError, "eye.#{kind} was given by: #{degrees.inspect}. A turn is a number of " \
                                            "degrees. To fix this, give a number, like by: 2, or a number the game keeps."
                     end
        statements.each { |statement| @builder.record_statement(statement) }
        self
      end

      # Set part +part+ of the viewer to +number+.
      def store(part, number)
        @builder.record_statement(IR::Build.set(variable(part), fraction_node(number)))
      end

      def fraction_node(number)
        return self.class.fraction_node(number, "A viewer") if number.is_a?(Numeric) || number.is_a?(Value)

        refuse_bad_numbers!("move by:", [number])
      end

      def refuse_unknown_direction!(verb, direction, directions)
        return if directions.include?(direction)

        raise ArgumentError, "eye.#{verb} was given #{direction.inspect}. The directions are " \
                             "#{directions.map(&:inspect).join(', ')}. To fix this, use one of them."
      end

      def refuse_bad_numbers!(what, numbers)
        return if numbers.is_a?(Array) && numbers.length == 3 && numbers.all? { |n| n.is_a?(Numeric) || n.is_a?(Value) }
        return if what == "move by:" && numbers.all? { |n| n.is_a?(Numeric) || n.is_a?(Value) }

        raise ArgumentError, "eye.#{what} was given #{Messages::PlainWords.words_for_given(numbers)}. It takes numbers or values the game works " \
                             "out. To fix this, give three of them."
      end

      public

      # +number+ (a number, or a value the game works out) as a fraction with sixteen bits: a whole
      # value multiplied up, a fraction taken as it is. +who+ names what was given it, for the
      # friendly error a fraction of another size gets.
      def self.fraction_node(number, who) # :nodoc:
        return IR::Build.int(Fraction.scale(number, BITS)) if number.is_a?(Numeric)
        return number.node if number.fraction_bits == BITS
        return IR::Build.binop(:*, number.node, 1 << BITS) if number.fraction_bits.nil?

        raise ArgumentError, "#{who} was given a number with #{number.fraction_bits} fraction bits. It takes a " \
                             "whole number or a fraction like 0.5. To fix this, give one of those."
      end

      # How far from length one, and from square to the others, three written arrows are, as one
      # of the reasons a facing is refused, or nil when they are a facing.
      def self.unfit_arrows_reason(arrows) # :nodoc:
        return "an arrow is not of length one" unless arrows.all? { |arrow| (dot(arrow, arrow) - 1).abs <= SLACK }

        "two of its arrows are not square to each other" unless arrows.combination(2).all? { |one, other| dot(one, other).abs <= SLACK }
      end

      # The twelve starting numbers for +at+ and +facing+ (a Hash of :right, :up and :ahead, each
      # three numbers), in PARTS order, refused in plain words when they are not a spot and three
      # square arrows of length one.
      def self.starting_numbers(name, at, facing) # :nodoc:
        refuse_bad_spot!(name, at)
        arrows = %i[right up ahead].map { |arrow| facing.fetch(arrow) { refuse_bad_facing!(name, "it has no #{arrow}:") } }
        refuse_bad_arrows!(name, arrows)
        at.map(&:to_f) + arrows.flatten.map(&:to_f)
      end

      def self.refuse_bad_spot!(name, at)
        return if at.is_a?(Array) && at.length == 3 && at.all? { |number| number.is_a?(Numeric) && number.abs <= Place::FURTHEST }

        raise ArgumentError, "viewer :#{name} was given at: #{at.inspect}. A viewer stands at a spot of three " \
                             "numbers, across, up and ahead, each from -#{Place::FURTHEST} to #{Place::FURTHEST}. " \
                             "To fix this, give at: [x, y, z]."
      end

      def self.refuse_bad_arrows!(name, arrows)
        unless arrows.all? { |arrow| arrow.is_a?(Array) && arrow.length == 3 && arrow.all?(Numeric) }
          refuse_bad_facing!(name, "an arrow is not three numbers")
        end
        reason = unfit_arrows_reason(arrows)
        refuse_bad_facing!(name, reason) if reason
      end

      def self.refuse_bad_facing!(name, what)
        raise ArgumentError, "viewer :#{name} was given a facing: that cannot be: #{what}. A facing is three " \
                             "arrows, right:, up: and ahead:. Each is three numbers of length one, and each is " \
                             "square to the other two. To fix this, leave facing: out, or give arrows like " \
                             "right: [1, 0, 0], up: [0, 1, 0], ahead: [0, 0, 1]."
      end

      def self.dot(one, other) = one.zip(other).sum { |a, b| a * b }

      private_class_method :refuse_bad_spot!, :refuse_bad_arrows!, :refuse_bad_facing!, :dot
    end
  end
end
