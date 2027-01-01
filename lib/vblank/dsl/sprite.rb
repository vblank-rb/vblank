# frozen_string_literal: true

module VBlank
  module DSL
    # A picture that moves round the screen
    #
    # A sprite is a named picture with a place of its own that moves round the screen and leaves
    # no trail. `sprite :fish, at: [x, y]` hands one back, and the game moves it by changing its
    # `x` and `y`. There is no draw call to write: once a frame the framework draws each sprite
    # where it is now, so the game never clears or draws the screen again.
    #
    # This fish swims across the screen and turns round at each side.
    #
    # ```ruby picture=loop frames=176
    # screen :tiled, backdrop: rgb(1, 5, 12)
    # image :right, "." => :transparent,
    #               "#" => :orange,
    #               "o" => :white,
    #               "*" => :black do
    #   <<~ART
    #     .#..............................
    #     .##..............####...........
    #     .###........##############......
    #     .#####....##################....
    #     .######..####################...
    #     .######################ooo####..
    #     ..#####################o**#####.
    #     ...####################ooo#####.
    #     ...############################.
    #     ..#############################.
    #     .##########################.....
    #     .######..####################...
    #     .#####....##################....
    #     .###........##############......
    #     .##..............####...........
    #     .#..............................
    #   ART
    # end
    # image :left, "." => :transparent,
    #              "#" => :orange,
    #              "o" => :white,
    #              "*" => :black do
    #   <<~ART
    #     ..............................#.
    #     ...........####..............##.
    #     ......##############........###.
    #     ....##################....#####.
    #     ...####################..######.
    #     ..####ooo######################.
    #     .#####**o#####################..
    #     .#####ooo####################...
    #     .############################...
    #     .#############################..
    #     .....##########################.
    #     ...####################..######.
    #     ....##################....#####.
    #     ......##############........###.
    #     ...........####..............##.
    #     ..............................#.
    #   ART
    # end
    # fish = sprite :fish, at: [24, 24],
    #               facing: { right: :right, left: :left }
    # dx = 2
    # dy = 2
    # game_loop do
    #   fish.move dx, dy
    #   if fish.x >= 200
    #     dx = -2
    #     fish.face :left
    #   end
    #   if fish.x <= 24
    #     dx = 2
    #     fish.face :right
    #   end
    #   dy = -2 if fish.y >= 112
    #   dy = 2 if fish.y <= 24
    # end
    # ```
    #
    # ### What works on each screen
    #
    # | Method | `screen :tiled` | `screen :bitmap` |
    # |---|---|---|
    # | `x`, `y`, `move`, `move_to`, `clamp_to_screen`, `center_on_screen` | yes | yes |
    # | `face`, `play`, `hide`, `show` | yes | yes |
    # | `overlaps?` and the screen-edge tests | yes | yes |
    # | `draw_with` | yes | with `over_picture: true` |
    # | `blocked_by`, `can_move?` | yes | with `over_picture: true` |
    # | `face_angle`, `turn`, `angle`, `scale` | yes | with `over_picture: true` |
    # | `put_in_layer` | yes | no |
    #
    # Turning and resizing work on Game Boy Advance and DOS only. On Super Nintendo and Sega
    # Genesis, a painted screen cannot have a `background` yet, so nothing there blocks a sprite.
    #
    # On `screen :tiled` the console draws the sprite over the backgrounds itself. On
    # `screen :bitmap` the sprite is painted into the picture, and the pixels it covered are put
    # back when it moves. `sprite ..., over_picture: true` on `screen :bitmap` makes a sprite the
    # console draws instead, in front of all of the painted picture.
    #
    # A Ruby backtrace can name the class `HardwareSprite`. It is this same handle, for a sprite
    # the console draws.
    #--
    # The two classes are this one and HardwareSprite, which share SpriteHandle. This one is for a
    # painted screen. The repaint is injected after each `wait_vblank` and goes in two passes over
    # all the sprites (see #erase_node and #draw_node), so each captures clean background and never
    # a neighbour that has not been erased yet.
    #++
    class Sprite
      include Bounds       # gains overlaps? from left / top / right / bottom (its collision box)
      include PixelBounds  # ...and makes that overlaps? shape-accurate (per-pixel) by default
      include SpriteHandle # the methods a game calls on either kind of sprite

      Build = IR::Build

      # Built by Builder#sprite, which allocates the hidden variables and the backing
      # store and wires the boot-time draw. All the names it passes are hidden state
      # the player never sees; the position pair is what `x`/`y` expose.
      #
      # @param builder [Builder] the build these operations record into
      # @param name [Symbol] what the game called it (#inspect)
      # @param image [Symbol] the defined image drawn for this sprite
      # @param x [Symbol] the variable holding the sprite's current x (exposed as #x)
      # @param y [Symbol] the variable holding its current y (exposed as #y)
      # @param old_x [Symbol] where it was last drawn, so a move can erase there first
      # @param old_y [Symbol] the y half of the last-drawn position
      # @param active [Symbol] 1 while shown, 0 while hidden (guards the repaint)
      # @param buffer [Symbol] the backing store holding the pixels under the sprite
      # @param hitbox [Array(Integer,Integer,Integer,Integer)] the collision box [x, y, w, h]
      #   relative to the sprite's top-left (by default the box around its visible pixels)
      # @param pixel_perfect [Boolean] collide on the drawn pixels (true) or just the box (false,
      #   set when the sprite was given an explicit hitbox:)
      # @param layer [Symbol, nil] the layer it was declared in — its place in the stack
      # @param source [String, nil] the line it was declared on ("hero.rb:42"), which the
      #   per-frame repaint carries so the cost report can trace that work to this sprite
      # @param painted [Symbol] the variable that is 1 while the sprite is on the picture, with
      #   what it covered remembered (see #erase_node)
      # @param painted_while [Array<Array(Symbol, Integer | Array<Integer>)>] variables and the
      #   value each must hold (or one of the values, for a list) for the sprite to be painted,
      #   on top of being shown — what a scene's sprite
      #   needs to stay off the picture while its scene is not the one running
      # @param scene [Symbol, nil] the scene it was declared inside, if any
      def initialize(builder, x:, y:, old_x:, old_y:, active:, buffer:, hitbox:, pixel_perfect: true,
                     name: nil, image: nil, poses: nil, facing_var: nil, facing_dirs: nil,
                     frame_var: nil, frames_per_dir: 1,
                     clips: nil, clip_off_var: nil, clip_len_var: nil, layer: nil, source: nil,
                     painted:, painted_while: [], scene: nil)
        @builder = builder
        @name = name               # what the game called it, for a message
        @source = source
        @painted = painted
        @painted_while = painted_while
        @scene = scene
        @show_nodes = [] # every `show` written so far, so #wait_to_paint can reach them
        @hide_nodes = [] # ...and every `hide`
        @leave_nodes = [] # ...and every rub-out as another scene takes over (#leave_with_scene_node)
        @line_node = nil # what the line of a sprite made in the game loop paints (#paint_where_made)
        @line_rub_out = nil # ...and what rubs it out for the game to paint there
        @cleared_var = nil # the variable a clear sets, for a sprite made in the loop
        @drawn_on_top = false # whether its line draws over painting further out
        @drawn_while = [] # what the repaint waits for, and not a `show` (#gate_repaint_on_made_flag)
        @shows_only_off_picture = false # whether a `show` leaves a sprite on the picture to the repaint
        @drawn_pose = nil # the variable of the pose last drawn, for a sprite that keeps it (#keep_drawn_pose)
        @layer = layer             # the layer it was declared in, or nil if the game names none
        @image = image             # a plain sprite draws this one image
        @poses = poses             # a faceted sprite draws poses[pose index] instead
        @pixel_perfect = pixel_perfect
        @facing_var = facing_var   # the variable holding the facing (or the single pose selector)
        @facing_dirs = facing_dirs # direction -> facing index, for face / auto-facing move
        @frame_var = frame_var     # a directional-animation OR named-clip frame variable; nil otherwise
        @frames_per_dir = frames_per_dir # frames per direction (1 unless a directional animation)
        @clips = clips             # named animations from an Aseprite sheet (name -> {off, len}); nil otherwise
        @clip_off_var = clip_off_var # the current clip's start offset (a named-clip sprite)
        @clip_len_var = clip_len_var # the current clip's length
        @x_var = x
        @y_var = y
        @old_x = old_x
        @old_y = old_y
        @active = active
        @buffer = buffer
        @hit_x, @hit_y, @hit_w, @hit_h = hitbox # collision box, offset from the sprite's top-left
      end

      # Where this sprite sits in the stack — the layer it was declared in, or nil in a
      # game that names no layers. A software sprite is painted into the one framebuffer
      # rather than handed to stacking hardware, so its layer is the order it is painted
      # in; the name is what sets what that order has to be.
      attr_reader :layer # :nodoc:
      # The variable that says whether the sprite is shown.
      def shown_variable = @active # :nodoc:

      # The variables a `sprite` line's `at:` starts, across and then down: where the sprite is, and
      # where it was last drawn.
      def place_variables = [[@x_var, @old_x], [@y_var, @old_y]] # :nodoc:

      # The statements that set this sprite's place as its line first runs, for a place the game
      # works out. None for a sprite given its place at power-on.
      def first_run_place_nodes = @first_run_place_nodes ||= [] # :nodoc:

      def add_first_run_place_node(node) # :nodoc:
        first_run_place_nodes << node
      end

      # The test of the statements the line runs the first time alone, or nil where it has none.
      attr_accessor :first_run_block # :nodoc:

      # The scene this sprite was declared inside, or nil for one every scene shows.
      attr_reader :scene # :nodoc:

      # What to call this sprite in a message. A software sprite has no name of its own —
      # it is named by the art it draws, which is the word the author typed.
      def picture_name = @image || @poses&.first # :nodoc:

      # What per-pixel collision (see PixelBounds) reads off this sprite: the build to
      # record into, its picture set, the pose it's showing now, and whether it collides
      # on its drawn pixels at all.
      def pixel_perfect? = @pixel_perfect # :nodoc:
      def collision_builder = @builder # :nodoc:
      def collision_poses = @poses || [@image] # :nodoc:
      def collision_pose = pose_index_node # :nodoc:

      # Where this sprite keeps its state, for reading it back under +name+ (IR::SpriteReading).
      def reading_named(name) # :nodoc:
        IR::SpriteReading.new(name: name, x: @x_var, y: @y_var, shown: @active, poses: @poses || [@image],
                              facing: @facing_var, frame: @frame_var, frames_per_facing: @frames_per_dir,
                              clip_start: @clip_off_var)
      end

      # Which pose to show right now, as a value node. A plain sprite is pose 0. A facing
      # or frames sprite is its selector. A directional animation composes the two, so the
      # frame animates within whichever direction the sprite faces (facing *
      # frames_per_direction + frame). A named-clip sprite (from Aseprite) is the current
      # clip's start offset plus the frame within it.
      def pose_index_node # :nodoc:
        return Build.binop(:+, Build.var_ref(@clip_off_var), Build.var_ref(@frame_var)) if @clip_off_var
        return Build.int(0) unless @facing_var
        return Build.var_ref(@facing_var) unless @frame_var

        Build.binop(:+, Build.binop(:*, Build.var_ref(@facing_var), Build.int(@frames_per_dir)),
                    Build.var_ref(@frame_var))
      end

      # Refuses +value+ for a sprite's `x=` or `y=` unless it is a plain whole number.
      def self.refuse_unplain_place!(value) # :nodoc:
        return if value.is_a?(Integer)

        raise ArgumentError, "A sprite's `x` or `y` set above `game_loop` must be a plain number, like `hero.x = 40`. " \
                             "You gave #{Messages::PlainWords.words_for_given(value)}. To fix this, use `move_to`, " \
                             "or set `x` and `y` in the code that runs each frame."
      end

      # What a painted sprite refuses takes any arguments, so that a call written wrongly is refused
      # in the same words.
      #
      # Turning needs the console's sprite rotate/scale; a painted sprite is drawn pixel by pixel.
      def face_angle(*, **) # :nodoc:
        raise ArgumentError, turn_refused_message
      end

      def turn(*, **) # :nodoc:
        raise ArgumentError, turn_refused_message
      end

      def angle # :nodoc:
        raise ArgumentError, turn_refused_message
      end

      def angle=(*, **) # :nodoc:
        raise ArgumentError, turn_refused_message
      end

      # A painted sprite is copied to the screen pixel for pixel, with no step where a different
      # size could come out.
      def scale(*, **) # :nodoc:
        raise ArgumentError, resize_refused_message
      end

      def scale=(*, **) # :nodoc:
        raise ArgumentError, resize_refused_message
      end

      def blocked_by(*, **) # :nodoc:
        raise ArgumentError, walls_refused_message
      end

      def can_move?(*, **) # :nodoc:
        raise ArgumentError, walls_refused_message
      end

      # A painted screen keeps a whole colour in every pixel, so there is no list of colours to
      # swap.
      def draw_with(*) # :nodoc:
        raise ArgumentError,
              "The #{inspect} is on `screen :bitmap`, so it cannot draw_with other colors. That screen keeps a " \
              "whole color in every pixel, so the sprite has no list of colors to swap. To fix this, use " \
              "`screen :tiled`, or declare the sprite with `over_picture: true`. Or draw a second picture in " \
              "the other colors."
      end

      # This sprite is painted into the one picture, back to front by the layer it was declared in,
      # so there is nothing for it to go behind later.
      def put_in_layer(*, **) # :nodoc:
        raise ArgumentError,
              "The #{inspect} is on `screen :bitmap`, so it cannot put_in_layer. That screen paints its " \
              "backgrounds into the picture one time, so a sprite cannot move behind them later. To fix " \
              "this, use `screen :tiled`."
      end

      # The sprite as a message names it: by the name the game gave it, never by its class.
      def inspect = "sprite :#{@name || picture_name}" # :nodoc:

      # Make this sprite wait for +name+ to hold +value+ before it is painted, on top of
      # whatever it waits for already. For something only known once the whole game is
      # declared: that some scene draws on a screen with no picture to paint a sprite into
      # (see Builder::Sprites#finalize_scene_sprite_handover).
      #
      # A `show` paints on the spot, and the ones already written did not know to wait, so
      # each is given its statements again.
      def wait_to_paint(name, value) # :nodoc:
        @painted_while = [*@painted_while, [name, value]]
        write_shows_again
        @line_node&.set_operand(:cond, line_test)
      end

      # Make each `show` paint only where the sprite is off the picture, and leave the rest to the
      # repaint. For a tear-free screen: a sprite hidden on one of its two pictures is still on the
      # other as they trade places, until the repaint that follows rubs it out, and a timer's tick
      # or `once_a_frame` can show it again in between. Painted then, it would cover itself.
      def show_only_off_picture # :nodoc:
        @shows_only_off_picture = true
        write_shows_again
      end

      # The per-frame repaint runs in two passes across every sprite (see
      # Builder#wait_vblank): first each sprite is erased from where it was, then each
      # is drawn where it is now. Splitting it this way is what lets sprites overlap
      # cleanly — every sprite is gone before any capture happens, so one never grabs
      # another's pixels (which would smear when it later moves off). These two nodes
      # are the two passes.

      # Both carry the line the sprite was declared on: nobody wrote these statements, and
      # the work they do is this sprite's, so that is where a cost report should point.
      #
      # Whether a sprite is shown and whether it is on the picture are two questions, and each
      # sprite keeps a variable for each. Shown is what the game sets with `hide` and `show`.
      # On the picture is a fact about the pixels: the sprite was drawn, what it covered is
      # remembered, and nothing has replaced that part of the picture since. They come apart
      # in two ways. A scene's sprite is shown the whole game and painted only while its scene
      # runs. And any sprite stops being on the picture the moment the game clears the screen
      # under it, though it is still shown and will be drawn again.
      #
      # Erasing asks the second, because only a sprite that is on the picture has pixels worth
      # putting back; put back after a clear, they are a square of the picture that went.
      # Drawing asks the first, and for a scene's sprite whether its scene is the one running.

      # Pass one: erase this sprite from where it was last drawn, restoring what it
      # covered. A no-op while the sprite is not on the picture.
      def erase_node # :nodoc:
        take_off_picture.default_source!(@source)
      end

      # The same rub-out, written where another scene takes over from this sprite's: the others
      # stand as it goes, so it takes its turn among those in front (Builder::SpritesInTurn).
      def leave_with_scene_node # :nodoc:
        erase_node.tap { |node| @leave_nodes << node }
      end

      # Pass two: draw this sprite where it is now, remembering what's freshly under it
      # so the next frame's erase can put it back. A no-op while hidden.
      def draw_node # :nodoc:
        Build.if_(all_hold(@painted_while + @drawn_while, active_is(1)), *paint_nodes).default_source!(@source)
      end

      # Mark this sprite as not on the picture any more, without putting back what it covered.
      # For a sprite whose picture was replaced under it: the game cleared the screen, or a
      # scene on another kind of screen took over, and the pixels it remembers belong to a
      # picture that is gone.
      def forget_painting_node # :nodoc:
        Build.set(@painted, Build.int(0)).default_source!(@source)
      end

      # What a clear of the screen leaves of the sprite: off the picture, and, for one made in the
      # game loop, marked as cleared until its line or a `show` runs.
      def forget_after_clear_nodes # :nodoc:
        mark = Build.set(@cleared_var, Build.int(1)).default_source!(@source) if @cleared_var
        [forget_painting_node, *mark]
      end

      # Draw the sprite for the first time at its start (used by the sprite verb when
      # the sprite begins shown): capture what's under it and draw it there.
      def draw_initial # :nodoc:
        @first_paint = paint_nodes.each { |node| record(node) }
        self
      end

      # What the line of a sprite made in the game loop does: paint the sprite where it is, if it is
      # shown and is not on the picture (Builder::SpritesInLoop).
      def paint_where_made # :nodoc:
        @line_node = record(Build.if_(line_test, *paint_nodes))
        self
      end

      # The statement #paint_where_made recorded, or nil for a sprite not made in the game loop.
      attr_reader :line_node # :nodoc:

      # The variable that is 1 once the line of a sprite has run.
      def made_variable = :"#{@active}_made" # :nodoc:

      # Have the repaint leave the sprite alone until its line has run. A sprite that takes its
      # place on that run waits for it already, for a `show` too, so one test is enough.
      def gate_repaint_on_made_flag # :nodoc:
        @drawn_while = [[made_variable, 1]] unless @painted_while.include?([made_variable, 1])
      end

      # The variable that is 1 from a clear of the screen until the sprite's line or a `show` runs.
      def cleared_variable = :"#{@active}_cleared" # :nodoc:

      # Have a clear take the sprite off until its line runs, or a `show`, which puts it back even
      # where no `hide` came between. Only a game with a whole-screen clear asks for this.
      def gate_repaint_on_cleared_flag # :nodoc:
        @cleared_var = cleared_variable
        @drawn_while += [[@cleared_var, 0]]
        write_shows_again
      end

      # Can a `show` paint this sprite where no `hide` came before, a clear having taken it off?
      def shows_after_clear? = !@cleared_var.nil? # :nodoc:

      # Mark the sprite as off the picture where +covered+ holds, so no saved square of it is put
      # back (Builder::SpritesInLoop).
      def forget_drawn_node(covered) # :nodoc:
        forget = Build.set(@painted, Build.int(0))
        Build.if_(Build.binop(:and, on_picture, covered), forget).default_source!(@source)
      end

      # Rub the sprite out for the game to paint the picture there (Builder::SpritesInLoop).
      def rub_out_node_beside_painting # :nodoc:
        @line_rub_out = erase_node
      end

      # Have the line paint the sprite over what the game has painted, for painting outside the
      # line's own body (Builder::SpritesInLoop). One that has not moved or changed since it was
      # last drawn is drawn on top, with nothing put back under it.
      def draw_on_top_where_made # :nodoc:
        move = Build.if_(Build.binop(:and, on_picture, changed_since_drawn), put_back_covered,
                         Build.set(@painted, Build.int(0)))
        paint = Build.if_(Build.binop(:==, ref(@painted), Build.int(0)), *paint_nodes)
        paint.else = Build.else_(Build.if_(on_picture, blit_op(ref(@x_var), ref(@y_var))))
        @line_node.set_operand(:cond, all_hold(@painted_while, active_is(1)))
        @line_node.children.clear
        [move, paint].each { |node| @line_node.add_child(node.default_source!(@source)) }
        @drawn_on_top = true
      end

      # Does the line draw over painting further out, on some pass (#draw_on_top_where_made)?
      def drawn_on_top? = @drawn_on_top # :nodoc:

      # The rub-out before painting in the line's own body, or nil.
      attr_reader :line_rub_out # :nodoc:

      # Run +nodes+ where the line is about to save what is under the sprite: it is off the
      # picture, or has moved or changed (#draw_on_top_where_made).
      def build_when_line_saves_node(nodes) # :nodoc:
        off = Build.binop(:==, ref(@painted), Build.int(0))
        saves = drawn_on_top? ? Build.binop(:or, off, changed_since_drawn) : off
        Build.if_(Build.binop(:and, active_is(1), saves), *nodes).default_source!(@source)
      end

      # The variable that says whether painting has covered the sprite on this pass
      # (Builder::SpritesInLoop).
      def cover_variable = :"#{@active}_cover" # :nodoc:

      # Take this sprite off for a line that paints one behind it, and mark it as taken off. With
      # +covered+, only where it is +near+ that one, or else not covered. Where painting follows,
      # not covered is not yet known, so away from that one only one whose line has run comes off.
      def take_off_for_line_node(covered:, near:, painting_follows:) # :nodoc:
        taken = on_picture
        if covered
          kept = painting_follows ? Build.binop(:==, ref(covered), Build.int(2)) : uncovered(covered)
          taken = Build.binop(:and, taken, Build.binop(:or, kept, near))
        end
        Build.if_(taken, put_back_covered, mark_node).default_source!(@source)
      end

      # Put it back where it was taken off so, as it was last drawn, saving what is under it now.
      # One the game has hidden since stays off. With +draw_again+, one still on the picture is
      # drawn again on top, with nothing saved. With +covered+, one that painting has covered since
      # it was taken off stays off too.
      def put_back_after_line_node(draw_again:, covered:) # :nodoc:
        shown = covered ? Build.binop(:and, active_is(1), uncovered(covered)) : active_is(1)
        back = Build.if_(shown, *cover_as_drawn_nodes, Build.set(@painted, Build.int(1)))
        back.else = Build.else_(Build.set(@painted, Build.int(0)))
        node = Build.if_(marked, back)
        node.else = Build.else_(Build.if_(on_picture_to_lift(covered), drawn_blit_op)) if draw_again
        node.default_source!(@source)
      end

      # The test that this sprite is on the picture and may be lifted over another. With +covered+,
      # not one that painting has covered and whose line has not run: it must not be put back over
      # the painting.
      def on_picture_to_lift(covered) # :nodoc:
        covered ? Build.binop(:and, on_picture, uncovered(covered)) : on_picture
      end

      # The test that no painting has covered this sprite since it was taken off.
      def uncovered(covered) = Build.binop(:!=, ref(covered), Build.int(1)) # :nodoc:

      # The statement of every `hide` and `show` written so far that puts back or saves what is
      # under the sprite; the rest of the work stands beside it (Builder::SpritesInTurn).
      def change_regions = regions_in(@hide_nodes + @show_nodes) # :nodoc:

      # The same statement of every rub-out as another scene takes over.
      def leave_regions = regions_in(@leave_nodes) # :nodoc:

      # The backing store holding the pixels under the sprite.
      attr_reader :buffer # :nodoc:

      # The place the sprite was last drawn at, across and down.
      def drawn_at = [ref(@old_x), ref(@old_y)] # :nodoc:

      # Where the sprite is now, so where it is painted next.
      def placed_at = [ref(@x_var), ref(@y_var)] # :nodoc:

      # Keep which picture the sprite is drawn with, each time it is drawn, for a sprite that is put
      # back as it was. The `show`s already written did not know to. Returns the variable, or nil
      # for a sprite of one picture.
      def keep_drawn_pose # :nodoc:
        return unless faceted?
        return @drawn_pose if @drawn_pose

        @drawn_pose = :"#{@painted}_pose"
        [*@show_nodes, @line_node].compact.each { |shown| shown.walk.find { |node| node.kind == :save_region }.parent.add_child(drawn_pose_node) }
        @drawn_pose
      end

      def drawn_pose_node = Build.set(@drawn_pose, pose_index_node) # :nodoc:

      # The three steps that take a sprite off while one behind it changes, and put it back as it
      # was last drawn (Builder::SpritesInTurn). The mark is a number of its own in the variable
      # that is 1 while the sprite is on the picture.
      def mark_node = Build.set(@painted, Build.int(TAKEN_OFF)) # :nodoc:

      def take_off_marked_node(mode) # :nodoc:
        work = painted_by_routine?(mode) ? Build.call(uncover_name(mode)) : put_back_covered
        Build.if_(marked, work).default_source!(@source)
      end

      def put_back_marked_node(mode) # :nodoc:
        work = painted_by_routine?(mode) ? [Build.call(cover_name(mode))] : cover_as_drawn_nodes
        Build.if_(marked, *work, Build.set(@painted, Build.int(1))).default_source!(@source)
      end

      # The names and bodies of the two routines that paint this sprite where and as it was last
      # drawn: one puts back what is under it, the other saves that and draws it.
      # There is a pair for each screen +mode+ whose lines call them (Builder::SpritesInTurn), and
      # nil stands for the one pair of a sprite whose lines are all on one kind of mode.
      def uncover_routine(mode) = [uncover_name(mode), [put_back_covered.default_source!(@source)]] # :nodoc:
      def cover_routine(mode) = [cover_name(mode), cover_as_drawn_nodes.each { |node| node.default_source!(@source) }] # :nodoc:

      # Have the `hide` or `show` that +region+ is a statement of call those routines for its
      # painting. A `show` notes where and as what it draws the sprite before it calls one.
      def call_painting_beside(region, mode) # :nodoc:
        (@routine_modes ||= Set.new) << mode
        holder = region.parent
        shows = region.kind == :save_region
        call = Build.call(shows ? cover_name(mode) : uncover_name(mode)).default_source!(@source)
        call.parent = holder
        at = holder.children.index { |node| node.equal?(region) }
        return holder.children[at] = call unless shows

        notes = holder.children[at + 2, 2] + holder.children.select { |node| node.kind == :set && node.var == @drawn_pose }
        holder.children.reject! { |node| notes.any? { |note| note.equal?(node) } }
        holder.children[at, 2] = [*notes, call]
      end

      # The test that this sprite is drawn on the picture now, with what it covered remembered.
      def on_picture # :nodoc:
        Build.binop(:==, ref(@painted), Build.int(1))
      end

      TAKEN_OFF = 2 # :nodoc:
      private_constant :TAKEN_OFF

      # The statements #draw_initial recorded, or nil for a sprite not painted where it is declared.
      attr_reader :first_paint # :nodoc:

      # The variables of what this sprite notes as it is painted: whether it is on the picture,
      # where, and the pose where it keeps one. With its patch, they are what it is rubbed out by.
      # On a tear-free screen there is a set for each of its two pictures
      # (Builder::SpritesOnTwoPages).
      def painting_notes = [@painted, @old_x, @old_y, @drawn_pose].compact # :nodoc:

      # The line the sprite was declared on.
      attr_reader :source # :nodoc:

      # Take this sprite off the picture while one behind it is painted, and put it back in front
      # (see Builder::Sprites#finalize_first_paints). The two go together: the first leaves the
      # sprite marked as on the picture, so the second draws only a sprite the first took off,
      # and not one the game cleared the screen under, which waits for the next repaint.
      def lift_node # :nodoc:
        Build.if_(on_picture, put_back_covered).default_source!(@source)
      end

      def put_back_in_front_node # :nodoc:
        Build.if_(on_picture, *save_and_draw_nodes, *keep_pose_nodes).default_source!(@source)
      end

      private

      def faceted?
        !@poses.nil?
      end

      def regions_in(changes)
        changes.filter_map { |change| change.walk.find { |node| %i[save_region restore_region].include?(node.kind) } }
      end

      def turn_refused_message
        "The #{inspect} cannot turn to an angle. Turning needs a sprite the console draws: one on " \
          "`screen :tiled`, or one declared with `over_picture: true` on `screen :bitmap`. " \
          "Or face a few fixed ways with `facing:` poses and `face` instead."
      end

      def resize_refused_message
        "The #{inspect} cannot change size. Resizing needs a sprite the console draws: one on " \
          "`screen :tiled`, or one declared with `over_picture: true` on `screen :bitmap`. " \
          "Or draw the sizes you need as separate `image`s and swap between them."
      end

      def walls_refused_message
        "The #{inspect} is on `screen :bitmap`, so it cannot stop at walls. To fix this, use " \
          "`screen :tiled`, or declare the sprite with `over_picture: true`."
      end

      # One axis of a move, by +delta+ pixels.
      def step(axis, delta)
        if axis == :x
          self.x += delta
        else
          self.y += delta
        end
      end

      # The across part of a move by numbers, written whether or not it is 0.
      def move_across(dx)
        step(:x, dx)
      end

      # What `hide` does first: put back what the sprite covered, if it is on the picture.
      def take_off_screen
        @hide_nodes << record(take_off_picture)
      end

      # What `show` does: mark a hidden sprite shown, and paint it now if it may be. A scene's
      # sprite shown while its scene may not paint yet is only marked as shown, and the repaint
      # before a later frame draws it (see Builder::Sprites#sprite_painting_state).
      def put_on_screen
        @show_nodes << record(Build.if_(show_test, *show_nodes))
      end

      # Capture what's under the current spot, draw the sprite there, and record that
      # spot as where it was last drawn (so the next erase targets it).
      def save_and_draw_nodes
        [Build.save_region(@buffer, ref(@x_var), ref(@y_var)),
         blit_op(ref(@x_var), ref(@y_var)),
         Build.copy(@old_x, @x_var),
         Build.copy(@old_y, @y_var)]
      end

      # The draw op for the sprite's image: a plain blit, or — if it has poses — a
      # blit of whichever pose it's currently facing.
      def blit_op(x_node, y_node, pose: nil)
        if faceted?
          Build.blit_pose(@poses, pose || pose_index_node, x_node, y_node, written_as: :sprite)
        else
          Build.blit(@image, x_node, y_node, written_as: :sprite)
        end
      end

      def ref(name)
        Build.var_ref(name)
      end

      def active_is(value)
        Build.binop(:==, ref(@active), Build.int(value))
      end

      def painted_by_routine?(mode) = @routine_modes&.include?(mode)

      def uncover_name(mode) = painting_routine_name("uncover", mode)
      def cover_name(mode) = painting_routine_name("cover", mode)

      def painting_routine_name(verb, mode)
        Messages::MadeNames.make(:sprites_in_turn, part: [verb, @painted.to_s.delete_prefix("__"), mode].compact.join("_"))
      end

      def cover_as_drawn_nodes
        [Build.save_region(@buffer, *drawn_at), drawn_blit_op]
      end

      # The blit of the sprite where and as it was last drawn.
      def drawn_blit_op = blit_op(*drawn_at, pose: @drawn_pose && ref(@drawn_pose))

      # The test that this sprite is taken off while one behind it changes.
      def marked
        Build.binop(:==, ref(@painted), Build.int(TAKEN_OFF))
      end

      # One test that every variable in +pairs+ holds its value, and +first+ too when given. A
      # value given as a list is any one of them: a scene picked by more than one number.
      def all_hold(pairs, first = nil)
        tests = pairs.map { |name, value| any_held(name, Array(value)) }
        [first, *tests].compact.reduce { |all, test| Build.binop(:and, all, test) }
      end

      # The test that the variable +name+ holds one of +values+.
      def any_held(name, values)
        values.map { |value| Build.binop(:==, ref(name), Build.int(value)) }
              .reduce { |either, other| Build.binop(:or, either, other) }
      end

      # The test that the sprite is not where, or not the picture, it was last drawn as.
      def changed_since_drawn
        moved = Build.binop(:or, Build.binop(:!=, ref(@old_x), ref(@x_var)), Build.binop(:!=, ref(@old_y), ref(@y_var)))
        @drawn_pose ? Build.binop(:or, moved, Build.binop(:!=, ref(@drawn_pose), pose_index_node)) : moved
      end

      # The test that the sprite is shown, may be painted and is not on the picture.
      def line_test = all_hold([*@painted_while, [@painted, 0]], active_is(1))

      # What `show` does to a hidden sprite: mark it shown, and paint it now if it may be.
      def show_nodes
        waits_for = @shows_only_off_picture ? [*@painted_while, [@painted, 0]] : @painted_while
        painting = waits_for.empty? ? paint_nodes : [Build.if_(all_hold(waits_for), *paint_nodes)]
        uncleared = Build.set(@cleared_var, Build.int(0)) if @cleared_var
        [Build.set(@active, Build.int(1)), *uncleared, *painting]
      end

      # The test that a `show` has something to do: the sprite is hidden, or a clear took it off.
      def show_test
        @cleared_var ? Build.binop(:or, active_is(0), Build.binop(:==, ref(@cleared_var), Build.int(1))) : active_is(0)
      end

      # Give each `show` written so far its statements again.
      def write_shows_again
        @show_nodes.each do |shown|
          shown.set_operand(:cond, show_test)
          shown.children.clear
          show_nodes.each { |node| shown.add_child(node) }
        end
      end

      # Draw the sprite where it is now and mark it as on the picture.
      def paint_nodes
        [*save_and_draw_nodes, Build.set(@painted, Build.int(1)), *keep_pose_nodes]
      end

      def keep_pose_nodes = @drawn_pose ? [drawn_pose_node] : []

      # Put back what the sprite covered, if it is on the picture, and mark that it no longer is.
      def take_off_picture
        Build.if_(on_picture, put_back_covered, Build.set(@painted, Build.int(0)))
      end

      def put_back_covered = Build.restore_region(@buffer, ref(@old_x), ref(@old_y))
    end
  end
end
