# frozen_string_literal: true

module VBlank
  module DSL
    # The console's own sprite: what `sprite` hands back on `screen :tiled`, or with
    # `over_picture: true`. Its methods are on Sprite's page (PublishedComments::ONE_PAGE).
    #--
    # Builder#wait_vblank lists every hardware sprite's object for the per-frame draw.
    #++
    class HardwareSprite
      include Bounds       # gains overlaps? from left / top / right / bottom (its collision box)
      include PixelBounds  # ...and makes that overlaps? shape-accurate (per-pixel) by default
      include SpriteHandle # the methods a game calls on either kind of sprite

      Build = IR::Build

      # Built by Builder#hardware_sprite, which reserves the object name, boots the
      # position/visibility variables, and records the object declaration. The names
      # passed here are hidden state the player never sees; `x`/`y` expose the position.
      #
      # @param builder [Builder] the build these operations record into
      # @param object_name [Symbol] the declared object this handle steers
      # @param x [Symbol] the variable holding the sprite's current x (exposed as #x)
      # @param y [Symbol] the variable holding its current y (exposed as #y)
      # @param active [Symbol] 1 while shown, 0 while hidden
      # @param hitbox [Array(Integer,Integer,Integer,Integer)] the collision box [x, y, w, h]
      #   relative to the sprite's top-left (by default the box around its visible pixels)
      # @param poses [Array<Symbol>] the sprite's picture(s), for the per-pixel collision test
      # @param pixel_perfect [Boolean] collide on the drawn pixels (true) or just the box (false,
      #   set when the sprite was given an explicit hitbox:)
      # @param facing_var [Symbol, nil] the variable holding which pose is showing (faceted only)
      # @param facing_dirs [Hash{Symbol=>Integer}, nil] direction -> pose index (faceted only)
      def initialize(builder, object_name:, x:, y:, active:, hitbox:, poses:, pixel_perfect:,
                     object_node: nil, facing_var: nil, facing_dirs: nil, frame_var: nil, frames_per_dir: 1,
                     clips: nil, clip_off_var: nil, clip_len_var: nil)
        @builder = builder
        @object_name = object_name
        @object_node = object_node # the IR object node; turning it swaps in a variable angle
        @angle_var = nil           # allocated the first time the sprite is told to turn
        @scale_var = nil           # ...and this the first time it is told to resize
        @x_var = x
        @y_var = y
        @active = active
        @hit_x, @hit_y, @hit_w, @hit_h = hitbox # collision box, offset from the sprite's top-left
        @poses = poses             # the picture(s) the per-pixel collision test reads
        @pixel_perfect = pixel_perfect
        @facing_var = facing_var   # the variable the object's pose selector reads (facing, or single pose)
        @facing_dirs = facing_dirs # direction -> facing index, for face / auto-facing move
        @frame_var = frame_var     # a directional-animation OR named-clip frame variable; nil otherwise
        @frames_per_dir = frames_per_dir # frames per direction (1 unless a directional animation)
        @clips = clips             # named animations from an Aseprite sheet (name -> {off, len}); nil otherwise
        @clip_off_var = clip_off_var # the current clip's start offset (a named-clip sprite)
        @clip_len_var = clip_len_var # the current clip's length
        @walls = nil               # solid-tile Boxes this sprite is blocked by (nil until blocked_by)
      end

      # What per-pixel collision (see PixelBounds) reads off this sprite: the build to
      # record into, its picture set, the pose it's showing now, and whether it collides
      # on its drawn pixels at all.
      def pixel_perfect? = @pixel_perfect # :nodoc:

      # The console draws this sprite, so no line of the game loop paints it (Sprite#line_node).
      def line_node = nil # :nodoc:

      # What the names of this sprite's own variables begin with, for a build that sets them again
      # (Builder#record_sprite_start_again).
      def state_variable_prefix = "#{@object_name}_" # :nodoc:
      def collision_builder = @builder # :nodoc:
      def collision_poses = @poses # :nodoc:
      def collision_pose = pose_index_node # :nodoc:

      # Where this sprite keeps its state, for reading it back under +name+ (IR::SpriteReading).
      def reading_named(name) # :nodoc:
        IR::SpriteReading.new(name: name, x: @x_var, y: @y_var, shown: @active, poses: @poses,
                              facing: @facing_var, frame: @frame_var, frames_per_facing: @frames_per_dir,
                              clip_start: @clip_off_var, angle: @angle_var, scale: @scale_var)
      end

      # Which pose is showing right now, as a value node — the same composition the object's
      # pose selector uses, so per-pixel collision reads the frame the console is drawing. A
      # plain sprite is pose 0, a facing/frames sprite is its selector, and a directional
      # animation is facing * frames_per_direction + frame.
      def pose_index_node # :nodoc:
        return Build.binop(:+, Build.var_ref(@clip_off_var), Build.var_ref(@frame_var)) if @clip_off_var
        return Build.int(0) unless @facing_var
        return Build.var_ref(@facing_var) unless @frame_var

        Build.binop(:+, Build.binop(:*, Build.var_ref(@facing_var), Build.int(@frames_per_dir)),
                    Build.var_ref(@frame_var))
      end

      # The object this handle drives — Builder#wait_vblank lists it for the per-frame
      # draw.
      attr_reader :object_name # :nodoc:
      # The variable that says whether the sprite is shown.
      def shown_variable = @active # :nodoc:

      # The variables a `sprite` line's `at:` starts, across and then down.
      def place_variables = [[@x_var], [@y_var]] # :nodoc:

      # None: the console draws this sprite, and its line starts its place each time it runs.
      def first_run_place_nodes = [] # :nodoc:

      # The object node itself, for the build to read where the sprite sits — its layer, its
      # scene — when it puts sprites in an order (see Builder#draw_in_order).
      attr_reader :object_node # :nodoc:

      # Where this sprite sits in the stack — the layer it was declared in, or nil in a
      # game that names no layers. It's read off the object itself rather than kept here
      # as well, so the handle and the program can never disagree about it.
      def layer = @object_node.layer # :nodoc:

      # Stops the sprite moving into a background's walls, the tiles its tileset marked
      # `solid:`, and returns the sprite.
      #
      # From then on #move is checked: a step that would put the sprite into a wall does not
      # happen, so it slides along walls and stops at them with no collision code of the
      # game's own. #can_move? asks before a move, to do something else when the way is
      # blocked. Setting `x` and `y` or calling #move_to is never checked, so a game can still
      # put the sprite anywhere.
      #
      # On `screen :tiled`, or with `over_picture: true`.
      #
      # ```ruby
      # world = background :maze, tiles: :bricks, map: MAZE   # bricks marked solid:
      # hero  = sprite :hero, at: [24, 24]
      # hero.blocked_by world
      # game_loop do
      #   wait_vblank
      #   hero.move :right if held(:right)   # walks until a wall, then stops
      # end
      # ```
      def blocked_by(background)
        Background.refuse_other_wall!(background)
        @solid_cells = background.solid_lookup
        @walls = @solid_cells ? [] : background.solid_boxes
        self
      end

      # Tests whether the sprite could take a step in a direction without going into a wall.
      #
      # The walls are the ones #blocked_by named, so call that first. The answer is a test, as
      # a comparison is, so write it after `if`.
      #
      # On `screen :tiled`, or with `over_picture: true`.
      #
      # ```ruby
      # if hero.can_move?(:left)
      #   hero.move :left
      # else
      #   bump
      # end
      # ```
      #
      # * `by:` - how many pixels the step is. It is 1 when left out.
      def can_move?(direction, by: 1)
        if @walls.nil? && @solid_cells.nil?
          raise ArgumentError, "call blocked_by(background) before can_move? — it needs to know the walls"
        end

        step_x, step_y = Direction.unit(direction)
        clear_of_walls(x + (step_x * by), y + (step_y * by))
      end

      # Turns the sprite to point at an exact angle, in degrees clockwise from upright, about
      # its own middle, and returns the sprite.
      #
      # Where #face swaps between a few fixed poses, this turns the picture itself to any
      # angle: a ship that points wherever it aims, a key that turns. The angle can be a number
      # written in the game or one it works out as it runs. It wraps, so 370 is the same as 10
      # and -90 the same as 270. A sprite that never turns is drawn upright and costs nothing
      # more.
      #
      # On `screen :tiled`, or with `over_picture: true`. Only the Game Boy Advance and DOS can turn
      # a sprite.
      #
      # ```ruby
      # ship.face_angle 90    # point to the right
      # ship.face_angle aim   # point the way `aim` holds
      # ```
      #--
      # The first turn makes this a rotating sprite (see #ensure_rotatable); the console
      # rotates it in hardware.
      #++
      def face_angle(degrees)
        ensure_rotatable
        turned = Value.whole(degrees)
        fixed = Value.fixed_number(turned)
        if fixed
          record(Build.set(@angle_var, Build.int(fixed % 360)))
        else
          angle.write_value(turned)
          wrap_angle
        end
        self
      end

      # Turns the sprite by a number of degrees from the way it points now, and returns the
      # sprite.
      #
      # A positive number turns it clockwise and a negative one the other way. Call it every
      # frame to spin steadily or to steer. The angle wraps, so it can keep turning either way
      # (see #face_angle).
      #
      # `degrees` is a whole number. To turn by fractions, keep the angle in a number of your own,
      # add the fraction to it, and give its `.to_i` to #angle=.
      #
      # On `screen :tiled`, or with `over_picture: true`. Only the Game Boy Advance and DOS can turn
      # a sprite.
      #
      # ```ruby
      # ship.turn(-3) if held(:left)
      # ship.turn 3 if held(:right)
      # ```
      def turn(degrees)
        ensure_rotatable
        angle.write_increase(Value.whole(degrees))
        wrap_angle
        self
      end

      # The way the sprite points, in degrees clockwise from upright, from 0 to 359, as a
      # number to read and compare.
      #
      # ```ruby
      # ship.x += 1 if ship.angle == 90   # pointing right
      # ```
      #
      # Reading it makes the sprite one that can turn, as #face_angle does.
      #
      # On `screen :tiled`, or with `over_picture: true`. Only the Game Boy Advance and DOS can turn
      # a sprite.
      def angle
        ensure_rotatable
        Value.new(@builder, Build.var_ref(@angle_var), name: @angle_var)
      end

      # Points the sprite at an angle: `ship.angle = 90` is `ship.face_angle 90`, wrapped the same.
      # A fraction the game works out is refused, as is one given to `ship.angle +=`: the angle
      # is read back whole, so `ship.angle = ship.angle + 0.5` would never turn it. Keep the angle
      # in a number of your own, and give its `.to_i`.
      #
      # On `screen :tiled`, or with `over_picture: true`. Only the Game Boy Advance and DOS can turn
      # a sprite.
      def angle=(degrees)
        face_angle(degrees)
        degrees
      end

      # Draws the sprite bigger or smaller about its own middle, and returns the sprite; with
      # no size, returns the size as a number to read and change.
      #
      # 1.0 is the size it was drawn at, 2.0 twice as big and 0.5 half: a boss that swells, a
      # coin that pops when it is picked up, an enemy that shrinks into the distance. The size
      # can hold a fraction, and a sprite can turn (#face_angle) and change size at once for
      # the cost of either. Twice the drawn size is the most: the console gives a turned sprite
      # a box twice as wide and tall to swing its corners through, and past that the picture's
      # edges are cut off.
      #
      # On `screen :tiled`, or with `over_picture: true`. Only the Game Boy Advance and DOS can
      # resize a sprite.
      #
      # ```ruby
      # coin.scale 1.6                    # half again as big
      # coin.scale size                   # whatever `size` holds this frame
      # coin.scale = 1.0                  # ease it back to its own size
      # ```
      def scale(size = nil)
        ensure_scalable
        return scale_value if size.nil?

        if size.is_a?(Numeric) && size <= 0
          raise ArgumentError,
                "a sprite's size must be more than 0. You gave #{size.inspect}. " \
                "1.0 is the size it was drawn at, 0.5 is half. To make it vanish, use `hide`."
        end
        self.scale_value = size
        self
      end

      # Sets the size, so `coin.scale += 0.1` reads as Ruby reads it: the size now plus a tenth.
      #
      # On `screen :tiled`, or with `over_picture: true`. Only the Game Boy Advance and DOS can
      # resize a sprite.
      def scale=(size)
        scale(size)
        size
      end

      # The size variable as a handle. It carries a fraction, so
      # `scale += (2.0 - scale).clamp(-0.1, 0.1)` and `scale * 2` mean what they read as.
      def scale_value # :nodoc:
        Value.new(@builder, Build.var_ref(@scale_var), name: @scale_var,
                            fraction_bits: Fraction::DEFAULT_BITS)
      end

      # Draws the sprite with a different list of colours from now on, and returns the sprite.
      #
      # The lists are declared with `colors`, see-through first, and matched to the sprite's
      # own `colors:` list by place, so the shape and shading stay as drawn and only the
      # colours change. Given a list of lists and `showing:`, it draws with the one a number
      # picks, counting from 0; a number outside the list draws the sprite in its own colours.
      # `:own` goes back to its own colours. The change shows on the frame the sprite's place
      # and pose next do, never before or after them.
      #
      # On `screen :tiled`, or with `over_picture: true`.
      #
      # ```ruby
      # ship.draw_with :hurt                                     # one list
      # ship.draw_with [:warm1, :warm2, :warm3], showing: step   # one of several, by a number
      # ship.draw_with :own                                      # back to its own colours
      # ```
      #
      # A sprite whose poses are drawn from several lists shows each pose in its own list's
      # colours, and no one other list lines up with them all. Given a hash, it can follow its
      # lists: name each list it follows, drawn with itself, and a pose drawn from that list
      # shows what the list holds now, whatever the game sets it to hold with `recolor`. A list
      # left out stays as drawn. Or the hash can draw every one of its lists with one other
      # list, place for place: a flash of white for an enemy whatever its kind's colours.
      #
      # ```ruby
      # part.draw_with({ title_1: :title_1, title_2: :title_2 })   # follow both lists
      # enemy.draw_with({ crawler: :white, flyer: :white })        # every list drawn white
      # ```
      #
      # * `showing:` - a number that picks one list of the list given.
      def draw_with(which, showing: nil)
        subject = "The sprite :#{@object_node.declared || @poses.first}"
        # A list a pose's frame picks as the game starts (Builder#list_chosen_at_start?) is
        # followed, as the build that holds the pack draws the sprite with the list it names.
        which = { which => which } if which.is_a?(Symbol) && @builder.list_chosen_at_start?(which)
        if which.is_a?(Hash) && @builder.one_list_for_pose_lists?(which)
          refuse_following_and_swapping!(subject) if @object_node.follows_each
        elsif which.is_a?(Hash)
          one_list = @builder.follow_pose_lists(@object_node, which, poses: @poses, showing: showing, subject: subject)
          refuse_following_and_swapping!(subject) if @recolors && one_list.nil?
          return self unless one_list

          which = one_list
        end
        recolors
        undo_drawn_with_from_start unless which.is_a?(Symbol) && which != Recolors::OWN && showing.nil?
        @recolors.draw_with(Value.new(@builder, Build.var_ref(@colors_var), name: @colors_var), which, showing)
        self
      end

      # The sprite drawn with the list +name+ from power-on (`sprite ..., draw_with: name`): its choice
      # of colours starts at that list, so it never shows its own colours, and its object says so
      # (IR::Nodes::Object#drawn_with_from_start). The list is checked as #draw_with checks it. A
      # later `draw_with :own`, or a list picked by a number, which can name none, takes the mark away.
      def draw_with_from_power_on(name) # :nodoc:
        start = recolors.number_of_list(name)
        @colors_boot.value = Build.int(start)
        @object_node.drawn_with_from_start = true
        self
      end

      # Puts the sprite in another of the declared layers from now on, and returns the sprite.
      #
      # It is for a sprite that goes behind a room's top layer on its ground floor, in front of
      # it upstairs, and behind every layer on a flight of stairs. Given a list of layers and
      # `showing:`, it puts the sprite in the one a number picks, counting from 0; a number
      # outside the list leaves it in the layer it was declared in. The change shows on the
      # frame the sprite's place and pose next do, never before or after them. A sprite shown
      # `over_picture: true` is in front of all of the painted picture, and is refused.
      #
      # On `screen :tiled`.
      #
      # ```ruby
      # hero.put_in_layer :walking                                   # one layer
      # hero.put_in_layer [:upper, :walking, :stairs], showing: floor # one of several, by a number
      # ```
      #
      # * `showing:` - a number that picks one layer of the list given.
      def put_in_layer(which, showing: nil)
        if @object_node.over_picture
          raise ArgumentError,
                "The sprite :#{@object_node.declared || @object_name} is shown over_picture: true, so it is in front " \
                "of all of the painted picture. It cannot put_in_layer. To put a sprite behind part of a picture, " \
                "use `screen :tiled` and layers."
        end
        @layer_var ||= :"#{@object_name}_layer"
        @builder.put_objects_in_layer([@object_node], @layer_var, which, showing: showing,
                                                                         subject: "The sprite :#{@object_node.declared || @object_name}")
        self
      end

      # The sprite as a message names it: by the name the game gave it, never by its class.
      def inspect = "sprite :#{@object_node.declared || @poses.first}" # :nodoc:

      private

      # The lists the sprite can be drawn with, made the first time it is drawn with one.
      def recolors
        @recolors ||= begin
          @colors_var = :"#{@object_name}_colors"
          @colors_boot = @builder.make_object_recolorable(@object_node, @colors_var)
          Recolors.new(@builder, subject: "The sprite :#{@object_node.declared || @poses.first}", poses: @poses,
                                 choice_var: @colors_var)
                   .attach_object(@object_node)
        end
      end

      # A sprite drawn with a list from power-on (#draw_with_from_power_on) told its own colours, or a
      # list picked by a number, can show its own colours after all, from where that is written on.
      # It still starts in the list it was declared with.
      def undo_drawn_with_from_start = (@object_node.drawn_with_from_start = nil)

      # A sprite that follows its lists shows what each list holds, and one drawn with one other list
      # shows that list: it cannot be told both.
      def refuse_following_and_swapping!(subject)
        raise ArgumentError,
              "#{subject} was told to follow its lists, like `draw_with({ warm: :warm, cold: :cold })`, and to draw " \
              "them with one other list, like `draw_with({ warm: :white, cold: :white })`. A sprite can do one of " \
              "these, not both. To fix this, choose one. To change the colors of a list it follows, use `recolor`."
      end

      # Move +delta+ pixels along one axis. With no walls it's a plain nudge; blocked, it
      # happens only if the sprite's box at the destination is clear of every wall (each
      # axis checked on its own, so the sprite can still slide along a wall it's pressed
      # against).
      def step(axis, delta)
        var = axis == :x ? x : y
        if @solid_cells.nil? && (@walls.nil? || @walls.empty?)
          var.write_increase delta
        else
          target_x = axis == :x ? x + delta : x
          target_y = axis == :y ? y + delta : y
          var.write_increase delta if clear_of_walls(target_x, target_y)
        end
      end

      # A {Condition} true when the sprite's box, placed at (target_x, target_y), doesn't
      # overlap any wall. "Doesn't overlap" is separated on some axis — the destination
      # ends at or before a wall begins, or begins at or after it ends — so a sprite can
      # rest flush against a wall (touching isn't overlapping) yet never cross into one.
      def clear_of_walls(target_x, target_y)
        return emit_tile_check(target_x, target_y) if @solid_cells

        left = target_x + @hit_x
        top = target_y + @hit_y
        right = left + @hit_w
        bottom = top + @hit_h
        @walls.map do |wall|
          right <= wall.x || wall.right <= left || bottom <= wall.y || wall.bottom <= top
        end.reduce { |clear, test| clear && test }
      end

      # A {Condition} true when the sprite's box, placed at (target_x, target_y), is clear of
      # the background's solid tiles — asked of the grid rather than tested against every
      # rectangle the solid cells merge into.
      #
      # Why it is a routine and not written out here. The check is the same code wherever it
      # is used: the only things that change between one mover and the next are where it is
      # going, and those go in as arguments. Written out at each place that moves, a game
      # with eight movers emitted it sixteen times (each moves on two axes) and the game
      # loop stopped fitting in the console's quick memory — which slows down the whole
      # frame, not just the moving. Called, it is emitted once however many movers there are.
      def emit_tile_check(target_x, target_y)
        routine = @builder.tile_collision_routine(@solid_cells, @hit_x, @hit_y, @hit_w, @hit_h)
        @builder.write_value(routine.x, Value.node_for(target_x))
        @builder.write_value(routine.y, Value.node_for(target_y))
        @builder.call(routine.name)
        Value.new(@builder, Build.var_ref(routine.clear), name: routine.clear) == 1
      end

      def faceted?
        !@facing_var.nil?
      end

      # The across part of a move by numbers: a 0 moves nothing, and asks the walls nothing.
      def move_across(dx)
        step(:x, dx) if dx != 0
      end

      # What `hide` does first: nothing. The per-frame draw reads the flag and marks the object's
      # table slot unused.
      def take_off_screen; end

      # What `show` does: the next frame's draw reads the flag.
      def put_on_screen
        record(Build.set(@active, Build.int(1)))
      end

      # Allocate this sprite's rotation-angle variable and attach it to the object the
      # first time the sprite is told to turn — so an object that never turns keeps its
      # constant-0 angle and stays upright for free. Idempotent: later turns reuse it.
      def ensure_rotatable
        @angle_var ||= :"#{@object_name}_angle"
        @builder.make_object_rotatable(@object_node, @angle_var)
      end

      # The same idea for size: allocate the variable and attach it to the object the
      # first time the sprite is resized, so one that never is stays at its drawn size for
      # free. Idempotent.
      def ensure_scalable
        @scale_var ||= :"#{@object_name}_scale"
        @builder.make_object_scalable(@object_node, @scale_var)
      end

      # Fold the angle variable back into 0..359 after a set or turn. One truncated-
      # division modulo (a - (a / 360) * 360, the BIOS Div on hardware) lands it in
      # (-360, 360); a single conditional add of 360 then lifts a negative result into
      # range. Cheap, and it runs at most once per turn.
      def wrap_angle
        angle.write_value(angle - (angle / 360 * 360))
        angle.write_increase(360) if angle < 0
      end
    end
  end
end
