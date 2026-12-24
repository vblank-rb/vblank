# frozen_string_literal: true

module VBlank
  module DSL
    # What the two sprite classes share: the methods a game calls on either, each with its text in
    # one place. Sprite paints into the picture, HardwareSprite has the console draw it, and a game
    # never chooses between them (PublishedComments puts both on one page, Sprite's).
    #
    # A class that includes this keeps @builder, @x_var, @y_var, @active, the collision box
    # (@hit_x, @hit_y, @hit_w, @hit_h), @facing_var, @facing_dirs, @frame_var, @clips, @clip_off_var
    # and @clip_len_var, and defines what differs, privately: `step` (one axis of a move),
    # `move_across` (the across part of a move by numbers), `faceted?` (has poses to face with),
    # `take_off_screen` and `put_on_screen`.
    #
    # Must be in RubyCompiler::LIBRARY_GAME_FILES, as the classes are: the compiler walks these
    # methods where a game calls them.
    module SpriteHandle # :nodoc:
      Build = IR::Build

      # The sprite's x, the left of its picture in pixels from the left of the screen, as a
      # number the game changes like any other.
      #
      # ```ruby
      # hero.x += 2 if held(:right)
      # hero.x = 0 if hero.x < 0
      # ```
      #
      # The framework reads it every frame to know where the sprite is drawn.
      def x
        Value.new(@builder, Build.var_ref(@x_var), name: @x_var)
      end

      # The sprite's y, the top of its picture in pixels from the top of the screen, as a
      # number the game changes like any other.
      #
      # ```ruby
      # hero.y -= 2 if held(:up)
      # ```
      def y
        Value.new(@builder, Build.var_ref(@y_var), name: @y_var)
      end

      # Sets the x the sprite starts at, above `game_loop`, to a plain number. In game code,
      # `hero.x = ...` takes any number the game works out.
      #
      # ```ruby
      # hero.x = 40
      # ```
      #--
      # Reached only from setup on the compiler: per-frame code places a sprite itself
      # (RubyCompiler::Walk#place_sprite), and Ruby gives the setter's argument as the assignment's
      # answer, and a number the game works out is read where it is used, so `d.y = (d.x = d.x + 2)`
      # would read x after the store. A plain number alone is taken (Sprite.refuse_unplain_place!).
      #++
      def x=(value)
        Sprite.refuse_unplain_place!(value)
        x.write_value(value)
      end

      # Sets the y the sprite starts at, above `game_loop`, to a plain number. In game code,
      # `hero.y = ...` takes any number the game works out.
      #
      # ```ruby
      # hero.y = 60
      # ```
      def y=(value)
        Sprite.refuse_unplain_place!(value)
        y.write_value(value)
      end

      # The left edge of the sprite's collision box, in pixels from the left of the screen.
      #
      # The collision box is the rectangle round the sprite's visible pixels, or the `hitbox:`
      # the sprite was given. Its four edges are what Bounds#overlaps? and the screen-edge tests
      # read, so a sprite needs no box of its own.
      def left
        x + @hit_x
      end

      # The top edge of the sprite's collision box, in pixels from the top of the screen.
      def top
        y + @hit_y
      end

      # The right edge of the sprite's collision box: one pixel past its last column.
      def right
        x + @hit_x + @hit_w
      end

      # The bottom edge of the sprite's collision box: one pixel past its last row.
      def bottom
        y + @hit_y + @hit_h
      end

      # Moves the sprite a step in a direction, or by a number of pixels across and down, and
      # returns the sprite.
      #
      # A direction is one of `:up`, `:down`, `:left`, `:right`, `:up_left`, `:up_right`,
      # `:down_left` and `:down_right`, so pressing left reads "move left". A sprite given
      # `facing:` poses also turns to face the way it moves, when it has a pose for that way.
      # After #blocked_by, a step that would put the sprite into a wall does not happen.
      #
      # A step is a whole number of pixels. To move by fractions, keep the part of a pixel in a
      # number of your own: add the speed to it, move by its `.to_i`, then take that away from it.
      # The walls are asked about each step.
      #
      # ```ruby
      # rest += speed
      # hero.move rest.to_i, 0
      # rest -= rest.to_i
      # ```
      #
      # ```ruby
      # hero.move :left             # one pixel left
      # hero.move :left, by: 2      # two pixels at a time
      # hero.move :up_right, by: 3  # diagonals too
      # hero.move 2, -1             # two right and one up, for a speed the game keeps
      # ```
      #
      # * `by:` - how many pixels a step in a direction is. It is 1 when left out.
      def move(direction_or_dx, dy = nil, by: 1)
        if direction_or_dx.is_a?(Symbol)
          Direction.refuse_second_number!(dy)
          step_x, step_y = Direction.unit(direction_or_dx)
          step(:x, step_x * by) unless step_x.zero?
          step(:y, step_y * by) unless step_y.zero?
          # A sprite with poses turns to face the way it moves — press left, move AND
          # face left in one call. (Only for a direction it actually has a pose for.)
          face(direction_or_dx) if faceted? && @facing_dirs.key?(direction_or_dx)
        else
          move_across(direction_or_dx)
          step(:y, dy) if !dy.nil? && dy != 0
        end
        self
      end

      # Puts the sprite at an exact place, setting its `x` and `y` in one call, and returns the
      # sprite.
      #
      # ```ruby
      # ball.move_to 120, 80
      # ```
      def move_to(px, py)
        self.x = px
        self.y = py
        self
      end

      # Keeps the sprite wholly on the screen, and returns the sprite.
      #
      # It holds the sprite's place so that its collision box never crosses an edge, worked
      # out from the sprite's own size, so the game needs no numbers for the edges. Call it
      # after a move to keep a player inside the screen. A see-through margin round the picture
      # can still slide off. `stay_on_screen` is the same.
      #
      # ```ruby
      # hero.move :left if held(:left)
      # hero.clamp_to_screen
      # ```
      def clamp_to_screen
        width, height = @builder.console.screen_size
        @builder.clamp_variable!(x.name, -@hit_x, width - @hit_x - @hit_w)
        @builder.clamp_variable!(y.name, -@hit_y, height - @hit_y - @hit_h)
        self
      end
      alias stay_on_screen clamp_to_screen

      # Puts the sprite in the middle of the screen, worked out from its own size, and returns
      # the sprite.
      #
      # It is where a hero stands in a game whose world scrolls under them, or where a logo
      # sits on a title screen. It centres the sprite's collision box, which is the box round
      # its visible pixels unless it was given a `hitbox:`, so a picture with a see-through
      # margin still looks centred.
      #
      # ```ruby
      # logo.center_on_screen
      # ```
      def center_on_screen
        width, height = @builder.console.screen_size
        move_to(((width - @hit_w) / 2) - @hit_x, ((height - @hit_h) / 2) - @hit_y)
      end

      # Turns the sprite to the pose for a direction, where it stands, and returns the sprite.
      #
      # It is for a sprite given `facing:` poses, and for a direction it has a pose for. The
      # pose shows on the next frame. Given a list of poses and `showing:`, it shows the pose
      # a number the game works out picks, such as an animation step or a state, counting from
      # 0. That costs the same whatever the number of poses, and a number outside the list
      # leaves the pose as it was.
      #
      # ```ruby
      # hero.face :left
      # hero.face [:walk0, :walk1, :walk2], showing: step
      # ```
      #
      # * `showing:` - a number that picks one pose of the list given.
      #--
      # See Builder#write_picked_pose.
      #++
      def face(direction, showing: nil)
        unless faceted?
          raise ArgumentError,
                "The #{inspect} has no poses to face with — give it `facing: { left: :img_l, right: :img_r, ... }`"
        end
        unless showing.nil?
          @builder.write_picked_pose(direction, showing, subject: inspect,
                                                         row_of: ->(name) { @facing_dirs[name] }) do |row|
            record(Build.set(@facing_var, row))
          end
          return self
        end
        index = @facing_dirs[direction] or
          raise ArgumentError, "The #{inspect} cannot face #{direction.inspect} — it faces #{@facing_dirs.keys.join(', ')}"

        record(Build.set(@facing_var, Build.int(index)))
        self
      end

      # Plays a named animation from the sprite's Aseprite sheet, and returns the sprite.
      #
      # The animation is one of the sheet's tags. It runs from its first frame and loops until
      # the game plays another, showing from the next frame. It is for a sprite made with
      # `from_aseprite:`, and for a name the sheet has.
      #
      # ```ruby
      # bird = sprite :bird, at: [40, 80], from_aseprite: "bird.aseprite"
      # bird.play :flap if pressed(:a)
      # ```
      def play(clip)
        unless @clips
          raise ArgumentError,
                "The #{inspect} has no named animations to play — make it with `sprite ..., from_aseprite: \"file.json\"`"
        end

        info = @clips[clip] or
          raise ArgumentError, "The #{inspect} has no animation #{clip.inspect} — it has #{@clips.keys.join(', ')}"

        record(Build.set(@clip_off_var, Build.int(info[:off])))
        record(Build.set(@clip_len_var, Build.int(info[:len])))
        record(Build.set(@frame_var, Build.int(0)))
        self
      end

      # Takes the sprite off the screen, and returns the sprite.
      #
      # It keeps its place, and its place in the layers, and #show brings it back there. Hiding
      # a hidden sprite does nothing. On `screen :tiled`, and with `over_picture: true`, it is
      # gone from the next frame. On `screen :bitmap` the pixels it covered are put back.
      #
      # ```ruby
      # coin.hide if hero.overlaps?(coin)
      # ```
      def hide
        take_off_screen
        record(Build.set(@active, Build.int(0)))
        self
      end

      # Brings a hidden sprite back where it is, and returns the sprite.
      #
      # Showing a sprite that is showing does nothing. On `screen :tiled`, and with
      # `over_picture: true`, it shows from the next frame.
      #
      # ```ruby
      # coin.move_to 100, 40
      # coin.show
      # ```
      def show
        put_on_screen
        self
      end

      # A method that no sprite has. Ruby's own error names the class, which an author never meets.
      def method_missing(name, *arguments, &) # :nodoc:
        raise NoMethodError.new("undefined method '#{name}' for a sprite", name, arguments, receiver: self)
      end

      def respond_to_missing?(name, include_private = false) = super # :nodoc:

      # Ruby asks this of a sprite written where a number goes, as in `3 > hero`. Its own error
      # would name the class, which an author never meets.
      def coerce(_number) # :nodoc:
        raise ArgumentError, "The #{inspect} is not a number. To use its place, write `.x` or `.y` after its name."
      end

      # A sprite written inside a string.
      def to_s = inspect # :nodoc:

      private

      def record(node)
        @builder.record_statement(node)
      end
    end
  end
end
