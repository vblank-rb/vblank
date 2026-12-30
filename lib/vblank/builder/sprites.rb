# frozen_string_literal: true

module VBlank
  class Builder
    # Sprites
    #
    # A sprite is a named picture that moves around the screen. `sprite` makes one, and the handle
    # it returns moves it, turns it, hides it and shows it. A sprite can face the way it moves, with
    # a picture for each direction, or cycle through frames as an animation, and it has a collision
    # box for Bounds#overlaps?. `hide_sprites` keeps every sprite off the screen for one frame.
    #
    # ```ruby picture=once frames=60
    # VBlank.game "SPRITES", consoles: %i[gba] do
    #   screen :tiled, backdrop: rgb(3, 4, 7)
    #   image :hero, "." => :transparent,
    #                "#" => :yellow,
    #                "o" => :red do
    #     <<~ART
    #       .....######.....
    #       ...##########...
    #       ..############..
    #       .##############.
    #       .###oo####oo###.
    #       ####oo####oo####
    #       ################
    #       ################
    #       ################
    #       ###o########o###
    #       ####o######o####
    #       .####oooooo####.
    #       .##############.
    #       ..############..
    #       ...##########...
    #       .....######.....
    #     ART
    #   end
    #   hero = sprite :hero, at: [64, 72]
    #   game_loop do
    #     # walks to the middle and stops
    #     hero.x += 1 if hero.x < 112
    #   end
    # end
    # ```
    #
    # ```ruby
    # hero = sprite :hero, at: [100, 60]
    # game_loop { hero.x += 2 if held(:right) }
    # ```
    #--
    # Sprite creation: the `sprite` verb, software + hardware sprites, facing / frames /
    # directional / named-clip animation, and hitboxes.
    #++
    module Sprites
      # Makes a sprite: a named picture that moves around the screen and leaves no trail.
      #
      # The framework redraws it for you each frame, so you never call a draw verb or clear the
      # screen. It returns a handle whose `x` and `y` you steer with ordinary calculations.
      #
      # ```ruby
      # image :heart, "." => :transparent, "#" => :red do ... end
      # clear_screen :blue           # paint the field once, before the loop
      # hero = sprite :heart, at: [100, 60]
      # game_loop do
      #   hero.x += 2 if held(:right)
      # end
      # ```
      #
      # The kind of sprite you get follows the screen you chose. On a `screen :bitmap` it is a
      # software sprite, which remembers the pixels under itself and paints them back when it moves.
      # On a `screen :tiled` it is a hardware sprite: the console puts it over the background for
      # you, so it costs no per-pixel work and can stack cleanly over other sprites. The handle is
      # the same either way, Sprite#x, Sprite#y, Sprite#move and Sprite#move_to, so the game code
      # does not change.
      #
      # Pass `shown: false` for a sprite that starts hidden and appears later, such as a boss, a
      # power-up or a second player who joins mid-game. Its memory is reserved up front, because a
      # console has no allocating memory mid-game. Nothing is drawn until you show it (Sprite#show),
      # and while it is hidden the per-frame repaint skips it for almost nothing.
      #
      # ```ruby
      # boss = sprite :boss, at: [200, 40], shown: false
      # after(90, :seconds) { boss.show } # the boss turns up a minute and a half in
      # ```
      #
      # Give a sprite poses so that it can face the way it moves. `facing:` is a map from a
      # direction to a picture. The first entry is the pose it starts in, and `move(:left)` or
      # `face(:left)` turns it. This is swapping pictures and not turning the pixels to an angle.
      #
      # ```ruby
      # pac = sprite :pac, at: [100, 60],
      #              facing: { right: :pac_right, left: :pac_left, up: :pac_up, down: :pac_down }
      # pac.move :left, by: 2 if held(:left) # moves and faces left
      # ```
      #
      # Give `frames:`, a list of same-size pictures, and `rate:` to make the sprite a flipbook. The
      # framework cycles through the frames, one every `rate` frames, with nothing to drive by hand,
      # so a coin spins or a torch flickers. It combines with movement.
      #
      # ```ruby
      # spin = sprite :coin, at: [x, y], frames: [:coin1, :coin2, :coin3, :coin4], rate: 6
      # ```
      #
      # Or import the frames from a sprite sheet, an image file holding the frames in a row or a
      # grid. `frames_from:` names the file, which is found next to your script, and `tile:` is the
      # size of each frame. Every cell becomes a frame, in order.
      #
      # ```ruby
      # run = sprite :hero, at: [x, y], frames_from: "hero.png", tile: 16, rate: 8, transparent: true
      # ```
      #
      # A sprite takes exactly one of `facing:`, `frames:` and `frames_from:`, since each supplies
      # the sprite's pictures.
      #
      # * `name` - what the sprite is: the name a test, a bot or a probe reads it by, such as
      #   `player.sprite(:walker2).x`. It is also the picture it shows unless `image:` names another.
      # * `image:` - the picture it shows, where that is not the picture of its own name. Several
      #   sprites that show one picture each have a name of their own: `sprite :walker2, image:
      #   :walker`. The picture's size becomes the sprite's size. Not with `facing:`, `frames:` or
      #   the other settings that give it its pictures.
      # * `at:` - the sprite's starting place, as `[x, y]`. Where the line runs in the game loop, a
      #   scene or a `func` and a number here changes each pass, a painted sprite stays where the
      #   first run put it, and a sprite the console draws moves each time the line runs.
      # * `facing:` - a map from direction to picture, for a sprite that turns.
      # * `frames:` - same-size pictures to cycle as an animation.
      # * `frames_from:` - a sprite-sheet image file to slice into frames.
      # * `tile:` - the frame size for `frames_from:`, a number or `[width, height]`.
      # * `transparent:` - `true` to honour the sheet's cut-out background, so that only the figure
      #   draws and not a box around it.
      # * `rate:` - how many frames each animation frame lasts. It is required with `frames:` and
      #   `frames_from:`.
      # * `shown:` - `false` to start hidden until `show`. The default is `true`. A test, such as
      #   `score > 9`, is read one time for a painted sprite, the first time its line runs. For a
      #   sprite the console draws (on a `screen :tiled`, or with `over_picture: true`) it is read
      #   each time the line runs, so in the game loop the sprite follows the test.
      # * `colors:` - the list of colours every picture imported from a file is drawn from, as in
      #   `image ..., colors:`: a list, or the name of one declared with `colors`. It lets such a
      #   sprite be drawn with another list (Sprite#draw_with). It goes only with `frames_from:`,
      #   `facing_from:` and `from_aseprite:`, since pictures you declared yourself carry their own.
      # * `hitbox:` - the collision box, `:full`, a number to inset it by, or `[x, y, w, h]`.
      # * `over_picture:` - `true` on a `screen :bitmap` for the console's own sprite there too. The
      #   display draws it over the painted picture and never into it, so it costs no painting and
      #   nothing has to be put back when it moves. It is in front of all of the picture, which is
      #   right for a gun in the player's hands, a cursor or a marker, and wrong for something that
      #   should go behind part of the picture. On a `screen :tiled` it changes nothing.
      # * `in_front:` - `true` draws the sprite over a background's cells marked `cells_in_front:`
      #   as well as over everything else, as a cursor or a speech box frame sits over scenery its
      #   characters walk behind.
      # * `fixed:` - `true` keeps the sprite where the game puts it on the screen while `camera` and
      #   `shake_screen` move everything else, as a score bar stays still. Its `x` and `y` are screen
      #   places, not places in the world. Only on a `screen :tiled`.
      # * `draw_with:` - the name of a list declared with `colors` that the sprite is drawn with from
      #   power-on, as Sprite#draw_with draws it from where it is written: a second player in
      #   colours of their own. It never shows its own colours, so a console that keeps its colours
      #   by screen keeps none for them on a screen of only such sprites. A later `draw_with`
      #   changes it as ever.
      #--
      # A sprite's `hitbox:` default is per-pixel collision, gated by the visible-pixel box. The
      # in_front frame draws the sprite after every sprite not in front
      # (Builder#finalize_present_lists), so it is in front of those too: the console keeps a
      # priority bit in each sprite as it does in each cell. Returns a Sprite or a HardwareSprite.
      #++
      def sprite(name, image: nil, in_front: false, fixed: false, draw_with: nil, **settings)
        stop_walk_declaring_sprites
        DSL::Condition.refuse_as_option!(:sprite, :in_front, in_front)
        DSL::Condition.refuse_as_option!(:sprite, :fixed, fixed)
        refuse_image_beside_poses!(name, settings) if image
        refuse_fraction_place!(name, settings[:at])
        handle = sprite_handle(image || name, **settings)
        put_sprite_in_front!(name, handle) if refuse_bad_in_front!(name, in_front)
        keep_sprite_out_of_camera!(name, handle) if refuse_bad_fixed!(name, fixed)
        draw_sprite_with_from_power_on!(name, handle, draw_with) if draw_with
        declared_sprites << DeclaredSprite.new(name: name, handle: handle)
        handle
      end

      # A sprite declared `draw_with: list`, drawn with it from power-on
      # (HardwareSprite#draw_with_from_power_on). The list is the name of one list declared with
      # `colors`; the sprite's own colours, a set of lists or a hash are what `draw_with` is for.
      def draw_sprite_with_from_power_on!(name, handle, list)
        return handle.draw_with(list) unless handle.is_a?(DSL::HardwareSprite)

        if !list.is_a?(Symbol) || list == DSL::Recolors::OWN || list_chosen_at_start?(list)
          raise ArgumentError, "Sprite :#{name} has `draw_with: #{list.inspect}`. `draw_with:` needs the name of one list " \
                               "declared with `colors`. To show the sprite in its own colours, remove `draw_with:`. To " \
                               "change its colours while the game runs, use `draw_with` on the sprite."
        end
        handle.draw_with_from_power_on(list)
      end

      # A sprite in front (`in_front: true`) is drawn over a background's cells marked in front of
      # the sprites (`cells_in_front: true`) as well as over everything else, as a retail game's
      # cursor or speech box frame sits over scenery its characters walk behind: the console keeps
      # a priority bit in each sprite as it does in each cell. The frame draws it after every sprite
      # not in front (Builder#finalize_present_lists), so it is in front of those too. Hands back
      # whether it is in front.
      def refuse_bad_in_front!(name, in_front)
        return in_front if [true, false].include?(in_front)

        raise ArgumentError, "Sprite :#{name} was given `in_front: #{in_front.inspect}`. It must be true or false."
      end

      # A sprite's place is a whole number of pixels, and the bits of a number that holds a fraction
      # count parts of one: taken as they are, they put the sprite far off the screen.
      def refuse_fraction_place!(name, at)
        across, down = Array(at).map { |number| number.is_a?(DSL::Value) && number.fraction? }
        return unless across || down

        example = "[#{across ? 'across.to_i' : 16}, #{down ? 'down.to_i' : 16}]"

        raise ArgumentError, "Sprite :#{name} was given a number that holds a fraction in `at:`. A sprite's place is " \
                             "a whole number of pixels. To fix this, drop the fraction with `.to_i`, as in " \
                             "`sprite :#{name}, at: #{example}`."
      end

      # A sprite that is `fixed: true` stays where the game put it on the screen while `camera` and
      # `shake_screen` move everything else, as the letters of `draw_text` do. Hands back whether
      # it is fixed.
      def refuse_bad_fixed!(name, fixed)
        return fixed if [true, false].include?(fixed)

        raise ArgumentError, "Sprite :#{name} was given `fixed: #{fixed.inspect}`. It must be true or false."
      end

      # Mark the sprite as one the tiled camera does not move (Builder::Drawing#finalize_tiled_camera).
      # A sprite on a bitmap screen is painted into the picture, which the camera slides as one.
      def keep_sprite_out_of_camera!(name, handle)
        unless handle.is_a?(DSL::HardwareSprite)
          raise ArgumentError, "Sprite :#{name} was given `fixed: true`, and it is drawn into the picture of a " \
                               "`screen :bitmap`. A sprite stays fixed only on a `screen :tiled`. To fix this, " \
                               "use `screen :tiled`, or remove `fixed: true`."
        end
        @camera_fixed_objects << handle.object_node.name
      end

      # The sprite's own step marked in front. A sprite stamped into a painted screen has none, and
      # one in a layer is drawn where the layer is.
      def put_sprite_in_front!(name, handle)
        unless handle.is_a?(DSL::HardwareSprite)
          raise ArgumentError, "Sprite :#{name} was given `in_front: true`, and it is drawn into the picture of a " \
                               "`screen :bitmap`. A sprite is in front of cells only on a `screen :tiled`. To fix " \
                               "this, use `screen :tiled`, or remove `in_front: true`."
        end
        node = handle.object_node
        if node.layer
          raise ArgumentError, "Sprite :#{name} was given `in_front: true`, and it is in the layer :#{node.layer}. A " \
                               "sprite in front is drawn in front of every layer. To fix this, declare it outside " \
                               "`layer`, or remove `in_front: true`."
        end
        node.in_front = true
      end

      # One sprite as it was declared: its name and its handle, for #finalize_sprite_readings.
      DeclaredSprite = Data.define(:name, :handle)  # :nodoc:

      # The settings that give a sprite its pictures, which `image:` would contradict.
      POSE_SETTINGS = %i[facing frames frames_from facing_from from_aseprite].freeze  # :nodoc:

      # The sprites declared so far.
      def declared_sprites = @declared_sprites ||= []

      # `image:` names a sprite's one picture, so it cannot stand beside a setting giving it others.
      def refuse_image_beside_poses!(name, settings)
        given = POSE_SETTINGS.find { |setting| settings[setting] } or return

        raise ArgumentError, "Sprite :#{name} has both image: and #{given}:. Both say which pictures it shows. " \
                             "Use only one."
      end

      # Where each sprite keeps its state, under its name (Program#sprite_readings). A name several
      # sprites share is kept as an IR::SharedName, which says, when it is asked for, how to name
      # each; a game may share one, as a game made before names were read did, and reads none of them.
      def finalize_sprite_readings
        return if declared_sprites.empty?

        @program.sprite_readings = declared_sprites.group_by(&:name).map do |name, sprites|
          sprites.one? ? sprites.first.handle.reading_named(name) : IR::SharedName.new(name: name, count: sprites.size)
        end
      end
      private :declared_sprites, :refuse_image_beside_poses!, :draw_sprite_with_from_power_on!, :finalize_sprite_readings, :refuse_bad_in_front!,
              :put_sprite_in_front!, :refuse_bad_fixed!, :keep_sprite_out_of_camera!, :refuse_fraction_place!

      # Where a walk in plain Ruby game code that the game runs declares a sprite, the compiler
      # stops the walk here (RubyCompiler::PerFrameVerbs).
      private def stop_walk_declaring_sprites(words: false, given: nil) = nil

      # The sprite itself, painted on a bitmap screen or the console's own on a tiled one (#sprite).
      #
      # The choice for a `shown:` that is a test the game works out, such as `score > 9`: it is read
      # when the line makes the sprite, as `true` or `false` written there is. In setup Ruby reads
      # it so, one time. A painted sprite is made the first time its line runs, in the game loop, a
      # scene or a `func`, so the test is read then, and `hide` and `show` hold after. A sprite the
      # console draws (on a tiled screen, or with `over_picture: true`) is made again each time
      # its line runs (Builder#record_sprite_start_again), so the test is read each time.
      private def sprite_handle(name, at:, facing: nil, frames: nil, frames_from: nil, facing_from: nil,
                                from_aseprite: nil, dirs: nil, tile: nil, transparent: false, rate: nil, shown: true,
                                hitbox: nil, colors: nil, over_picture: false)
        imported = imported_colors(name, colors, imports: from_aseprite || facing_from || frames_from)
        refuse_non_boolean_over_picture!(over_picture)
        over = over_painted_picture?(over_picture)
        if from_aseprite
          reject_other_pose_sources!(name, facing: facing, frames: frames, frames_from: frames_from, facing_from: facing_from)
          poses, clips, width, height, durations = import_aseprite(name, from_aseprite, transparent, imported: imported)
          return clip_hardware_sprite(name, at: at, poses: poses, clips: clips, durations: durations, width: width, height: height, shown: shown, hitbox: hitbox, over_picture: over) \
            if @screen_mode == :tiled || over

          return clip_sprite(name, at: at, poses: poses, clips: clips, durations: durations, width: width, height: height, shown: shown, hitbox: hitbox)
        end
        if facing_from
          raise ArgumentError, "Sprite :#{name} has both facing: and facing_from:. They both set the facing poses. Use only one." if facing
          raise ArgumentError, "Sprite :#{name} has both facing_from: and frames:. They both set the sprite's pose. Use only one." if frames
          raise ArgumentError, "Sprite :#{name} has both facing_from: and frames_from:. They both slice a sheet for the pose. Use only one." if frames_from

          facing = import_facing(name: name, path: facing_from, tile: tile, dirs: dirs, transparent: transparent,
                                 imported: imported)
        end
        if frames_from
          raise ArgumentError, "Sprite :#{name} has both frames: and frames_from:. They both supply the frames. Use only one." if frames

          frames = import_frames(name: name, path: frames_from, tile: tile, transparent: transparent, imported: imported)
        end
        validate_animation!(name, facing, frames, rate, frames_from: frames_from)
        return hardware_sprite(name, at: at, facing: facing, frames: frames, rate: rate, shown: shown, hitbox: hitbox,
                                     over_picture: over) \
          if @screen_mode == :tiled || over

        poses, facing_dirs, width, height, frames_per_dir = resolve_sprite_art(name, facing, frames)
        has_poses = !poses.nil?
        animated_facing = frames_per_dir > 1 # a facing: with a list of frames per direction
        box = collision_box(name: name, images: poses || [name], width: width, height: height, hitbox: hitbox)
        start_x, start_y = at

        id = (@sprite_seq += 1)
        pos_x = :"__spr#{id}_x"
        pos_y = :"__spr#{id}_y"
        old_x = :"__spr#{id}_ox"
        old_y = :"__spr#{id}_oy"
        active = :"__spr#{id}_on"
        buffer = :"__spr#{id}_under"
        pose_var = (:"__spr#{id}_face" if has_poses) # the pose selector (a facing or a frame)
        frame_var = (:"__spr#{id}_frame" if animated_facing) # animation frame, composed with the facing

        # Hidden state, set at boot (console RAM isn't zero at power-on): the current
        # and last-drawn positions both start at `at`, the on/off flag records
        # whether the sprite starts visible, and a posed sprite starts on pose 0.
        start = shown_at_start(shown)
        place = place_at_start({ pos_x => start_x, pos_y => start_y })
        start_x, start_y = place.x, place.y
        boot = { pos_x => start_x, pos_y => start_y, old_x => start_x, old_y => start_y, active => (start.shown ? 1 : 0) }
        boot[pose_var] = 0 if has_poses
        boot[frame_var] = 0 if animated_facing
        boot.each do |var_name, value|
          at_boot(Build.set(var_name, DSL::Value.node_for(value)))
          ensure_var(var_name)
        end
        # A directional animation cycles the frame (its direction is chosen by `face`);
        # a plain frames: animation cycles the single pose selector.
        if animated_facing
          register_animation(frame_var, rate, frames_per_dir)
        elsif frames
          register_animation(pose_var, rate, poses.length)
        end

        # Reserve the backing store (always — its RAM is fixed at build time). A
        # sprite that starts shown is drawn once at its start (capture what's under it
        # and blit it) so it's on screen before the loop; one that starts hidden draws
        # nothing until `show`. (Declare a sprite after you've drawn its background, so
        # it captures the real scenery. A `clear_screen` after it, or a fill written to
        # cover the whole screen, is the one thing that is safe to draw later — see
        # #finalize_sprite_clears.)
        record(Build.backing_buffer(buffer, width:, height:, restored_only_after_save: true))

        handle = DSL::Sprite.new(self, x: pos_x, y: pos_y, old_x: old_x, old_y: old_y,
                                  active: active, buffer: buffer, hitbox: box, pixel_perfect: hitbox.nil?,
                                  name: name, image: (has_poses ? nil : name), poses: poses,
                                  facing_var: pose_var, facing_dirs: facing_dirs,
                                  frame_var: frame_var, frames_per_dir: frames_per_dir,
                                  layer: current_layer, source: caller_source_location,
                                  **sprite_painting_state(id))
        emit_first_run(handle, place.first_run, start.test) if place.first_run || start.test
        # A new game moves it back the way move_to does, and shows or hides it with its own verbs.
        add_sprite_to_part([pos_x, pos_y, pose_var], counted: [frame_var],
                                                     painted: Parts::SpriteShown.new(sprite: handle, shown: start.shown))
        declare_software_sprite(handle, start.shown)
      end

      # Keeps every sprite off the screen for one frame.
      #
      # The next frame drawn after this pass shows none, and the frame after that shows every one
      # where it would have been. Nothing about any sprite changes, so nothing has to be put
      # back. Call it on each pass to keep them off for longer. On a tiled screen the text is sprites
      # too, and it goes with them.
      #
      # Use it for the one frame where some sprites are not where they will be yet, such as the
      # frame a new room comes up, or a map screen opens. Without it that frame can show the
      # screen half moved. Here the hero goes through a door on the right and comes in on the
      # left, and no sprite shows while the move is under way:
      #
      # ```ruby
      # if hero.x > 232
      #   room += 1
      #   hero.move_to 0, hero.y
      #   hide_sprites
      # end
      # ```
      #
      # A game that fades between rooms needs none of this, since the fade hides that frame.
      #
      # A bitmap screen paints its sprites into the picture and has no layer of sprites to switch
      # off, so there it is an error.
      #--
      # The console draws its sprites as a layer of its own, and this switches that layer off
      # between frames and on again a frame later.
      #++
      def hide_sprites
        record(Build.hide_sprites)
        nil
      end

      # Make a hardware sprite able to turn (see HardwareSprite#face_angle / #turn):
      # allocate its rotation-angle variable, boot it to 0 (upright), and swap the
      # object's angle operand from its default constant 0 to that variable, so the
      # backends rotate the picture each frame. Idempotent — the first turn request
      # wires it up (the operand is still the constant 0), later ones find a variable
      # already there and return. An object that never turns keeps the constant 0 and
      # pays nothing for rotation. Called by the HardwareSprite handle, so it's public.
      # Hook a HardwareSprite handle calls to wire up its rotation (`face_angle`, `turn`), documented on `sprite`.
      def make_object_rotatable(object_node, angle_var)  # :nodoc:
        return unless object_node.angle.kind == :int # already turning (a variable angle)

        refuse_poses_of_many_sizes!(object_node, "turn")

        at_boot(Build.set(angle_var, Build.int(0)))
        ensure_var(angle_var)
        object_node.angle = Build.var_ref(angle_var)
      end

      # Make a hardware sprite able to change size (see HardwareSprite#scale): allocate
      # its size variable, boot it to "as drawn", and swap the object's scale operand
      # from its default constant to that variable. The same shape as
      # #make_object_rotatable, and for the same reason — a sprite that never resizes
      # keeps the constant and pays nothing. Called by the HardwareSprite handle.
      # Hook a HardwareSprite handle calls to wire up its size (`scale`), documented on `sprite`.
      def make_object_scalable(object_node, scale_var)  # :nodoc:
        return unless object_node.scale.kind == :int # already resizing (a variable size)

        refuse_poses_of_many_sizes!(object_node, "change size")

        # Declared with a Float, which is how a program marks "this holds a fraction" —
        # so the size variable carries its scale like any other, and 1.0 boots it to
        # exactly the constant it is replacing.
        var(scale_var, 1.0)
        object_node.scale = Build.var_ref(scale_var)
      end

      # Make a hardware sprite able to draw with other colours (see HardwareSprite#draw_with):
      # the same shape as #make_object_rotatable. Its choice starts at its own colours, and a
      # sprite never told otherwise keeps the constant and emits nothing for it. Hands back the
      # statement that sets the choice at power-on, nil where the sprite had one already.
      # Hook behind `draw_with` on a sprite: gives it somewhere to keep its choice of colours. Documented on `colors` and `draw_with`.
      def make_object_recolorable(object_node, colors_var)  # :nodoc:
        return unless object_node.recolor.kind == :int

        boot = Build.set(colors_var, Build.int(Build::NO_RECOLOR))
        at_boot(boot)
        ensure_var(colors_var)
        object_node.recolor = Build.var_ref(colors_var)
        boot
      end

      # Make a hardware sprite able to change layer (see HardwareSprite#put_in_layer): allocate
      # the variable that picks its layer, boot it to the layer it was declared in, and name it
      # on the object. Idempotent, and a sprite never moved names none and emits nothing for it.
      # Hook behind `put_in_layer` on a sprite, documented under Layers.
      def make_object_layer_choosable(object_node, layer_var)  # :nodoc:
        return if object_node.layer_pick # already names its variable

        at_boot(Build.set(layer_var, Build.int(Build::DECLARED_LAYER)))
        ensure_var(layer_var)
        object_node.layer_pick = layer_var
      end

      # Put sprites in another of the declared layers (see HardwareSprite#put_in_layer): one
      # sprite, or every sprite a pool's things are drawn as (Pool#put_in_layer), which share one
      # variable and so move together. +which+ is a layer name, or several picked by +showing+;
      # +subject+ names who was told, for the friendly errors.
      # Hook behind `put_in_layer` on a sprite and a pool, documented under Layers.
      def put_objects_in_layer(nodes, layer_var, which, showing:, subject:)  # :nodoc:
        names = Array(which)
        refuse_unknown_layers!(names, subject)
        if showing.nil? && names.length > 1
          raise ArgumentError,
                "#{subject} was told to put_in_layer #{names.length} layers and nothing to pick between " \
                "them. Say which one with showing:, like put_in_layer [:#{names.first}, ...], showing: floor."
        end
        if !showing.nil? && !which.is_a?(Array)
          raise ArgumentError,
                "#{subject} was told put_in_layer :#{which} and showing:, but that names one layer. " \
                "showing: picks between several, so give it a list: put_in_layer [:#{which}, :other], showing: ..."
        end

        nodes.each { |node| make_object_layer_choosable(node, layer_var) }
        start = layer_choice_offset(nodes, names)
        choice = DSL::Value.new(self, Build.var_ref(layer_var), name: layer_var)
        if showing.nil?
          choice.write_value start
        else
          write_picked_choice(choice, count: names.length, start: start, showing: showing,
                                      outside: Build::DECLARED_LAYER, subject: subject, verb: "put_in_layer a layer")
        end
      end

      # Refuse a layer a sprite was told to go in that the stack does not have, naming it.
      # Hook behind `put_in_layer` on a sprite and a pool, documented under Layers.
      def refuse_unknown_layers!(names, subject)  # :nodoc:
        if @layer_stack.empty?
          raise ArgumentError,
                "#{subject} was told to put_in_layer, and this game declares no layers. Declare the " \
                "stack first, back to front: layers :stairs, :ground, :walking, :scenery, :upper."
        end
        unknown = names.reject { |name| @layer_stack.include?(name) }
        unless unknown.empty?
          raise ArgumentError,
                "#{subject} was told to put_in_layer :#{unknown.first}, and the stack has no layer of that " \
                "name. The stack is #{list_of(@layer_stack)}, back to front."
        end
        names.each { |name| refuse_sprite_behind_shared_level!(subject, name) }
      end

      # A pose picked by a number the game works out (see HardwareSprite#face): +names+ are the
      # directions it may show, +showing+ counts into them from 0, and the block is handed the
      # row to write — a number, or a Value worked out as the game runs. +row_of+ turns a
      # direction name into its row, nil for one the thing does not have.
      #
      # Written as a test per pose, a pick is code that grows with the poses; this is one
      # bounded read whatever their number. Rows in order are a sum (`start + showing`); any
      # other order is read out of a table built into the cartridge, one entry per name. A
      # number outside the list writes nothing, so the pose stays as it was — what a counter
      # that has run past its last step should look like.
      # Hook behind `face ..., showing:` on a sprite and a pool instance, documented on `sprite`.
      def write_picked_pose(names, showing, subject:, row_of:)  # :nodoc:
        counted = DSL::Value.whole(showing)
        rows = picked_pose_rows!(names, subject, row_of)
        fixed = DSL::Value.fixed_number(counted)
        if fixed
          unless fixed.between?(0, rows.length - 1)
            raise ArgumentError, "#{subject} was told to face pose #{fixed} of a list of #{rows.length}. The " \
                                 "poses count from 0, so give a number from 0 to #{rows.length - 1}."
          end
          return yield Build.int(rows[fixed])
        end

        step = picked_step!(counted, subject, "face a pose")
        always = always_within?(step, rows.length)
        step = kept_step(step) unless always
        row = pose_row_picked_by(rows, step)
        return yield row.node if always

        yield row.node if step >= 0 && step < rows.length
      end

      # One of a run of +count+ choices, picked by a number the game works out: +choice+ (a
      # variable, or a pool's field) is set to +start+ plus +showing+, or to +outside+ when the
      # number names none of them. What a sprite's colours and its layer are both picked by.
      # +subject+ and +verb+ name what was told what, for the friendly errors.
      #
      # A handle's method can run this as Ruby (`put_in_layer` on a pool does), where an `if` on a
      # test of the game's would be true whatever the game's number is. So the test is recorded.
      # Hook behind `face ..., showing:` and `put_in_layer`: writes the choice a sprite's list picks. Documented on `sprite`.
      def write_picked_choice(choice, count:, start:, showing:, outside:, subject:, verb:)  # :nodoc:
        counted = DSL::Value.whole(showing)
        fixed = DSL::Value.fixed_number(counted)
        if fixed
          choice.write_value(fixed.between?(0, count - 1) ? start + fixed : outside)
        else
          step = picked_step!(counted, subject, verb)
          return choice.write_value(step + start) if always_within?(step, count)

          step = kept_step(step)
          named = ((step >= 0) & (step < count)).record_branch { choice.write_value step + start }
          named.else { choice.write_value outside }
        end
      end

      private

      # Is this sprite the console's own, shown over a picture the game paints? Only when the
      # game asked (`over_picture: true`) on a painted screen. On a tiled screen every sprite is
      # the console's already, so the setting changes nothing there and is taken quietly.
      def over_painted_picture?(asked) = asked && (@screen_mode.nil? || @screen_mode == :bitmap)

      def refuse_non_boolean_over_picture!(asked)
        return if [true, false].include?(asked)

        raise ArgumentError, "sprite over_picture: must be true or false. Got #{asked.inspect}."
      end

      # Where +names+ sit side by side among the layers +nodes+ can be put in, adding them at
      # the end when they do not — so a set picked by a number is that number plus where the
      # set starts, rather than a test per layer. Every node keeps the same list, since they
      # read one variable.
      def layer_choice_offset(nodes, names)
        known = nodes.first.layers || []
        found = (0..(known.length - names.length)).find { |at| known[at, names.length] == names }
        return found if found

        nodes.each { |node| node.layers = known + names }
        known.length
      end

      # A sprite turns and resizes about the middle of its picture, and poses of different
      # sizes each have a middle of their own, so one that turned would swing about another
      # point every time it changed pose. Refused, naming the sizes.
      def refuse_poses_of_many_sizes!(object_node, doing)
        sizes = object_node.poses.map { |pose| @images.fetch(pose) }.uniq
        return if sizes.size == 1

        raise ArgumentError,
              "The sprite :#{object_node.declared || object_node.poses.first} cannot #{doing}, because its poses " \
              "are of different sizes (#{sizes.map { |w, h| "#{w}x#{h}" }.join(', ')}). A sprite turns and " \
              "changes size about the middle of its picture. So each of these poses has a different middle. " \
              "To fix this, draw every pose at one size."
      end

      # +step+ is a read of a table every entry of which is from 0 to +count+ - 1, so whatever it
      # reads names one of +count+ choices, and needs no asking as the game runs: a pose stepped
      # through by a table of an animation's frames.
      def always_within?(step, count)
        node = step.node
        node = hidden_copy_source(node) if node.kind == :var_ref && step.hidden?
        return false unless node.kind == :table_get

        values = @table_values&.fetch(node.name, nil)
        !values.nil? && values.all? { |value| value.between?(0, count - 1) }
      end

      # What the hidden variable +node+ reads was set to, where the game's own line made it a copy
      # of one number (a pose picked by `blink[step]` is handed over as the copy). That is only
      # known where the variable is a copy made to be written once (#note_single_write), which the
      # build checks as it ends, and its `set` is in the open container. The node itself where that
      # is not to be seen.
      def hidden_copy_source(node)
        return node unless single_write?(node.name)

        written = @container_stack.last.children.reverse_each.find { |each| each.kind == :set && each.var == node.name }
        written ? written.value : node
      end

      # Scratch for a step worked out from an expression (see #kept_step): one variable for
      # every pick, since each pick reads it straight after writing it.
      PICKED_POSE_STEP = :_picked_pose_step  # :nodoc:

      def picked_pose_rows!(names, subject, row_of)
        unless names.is_a?(Array) && !names.empty?
          example = names.is_a?(Symbol) ? ":#{names}" : ":idle"
          raise ArgumentError,
                "#{subject} was told to face #{names.inspect} with showing:. showing: picks one pose from a list. " \
                "Give it a list of poses, like face [#{example}, :other], showing: step."
        end
        names.map do |name|
          row_of.call(name) or
            raise ArgumentError, "#{subject} cannot face #{name.inspect}. Give it that pose with `facing:`, or " \
                                 "take :#{name} out of the list."
        end
      end

      # The number +showing+ gives, as a Value, or a friendly error. +verb+ is what the subject
      # was told to do, as a phrase: "face a pose", "put_in_layer a layer".
      def picked_step!(showing, subject, verb)
        if showing.is_a?(Symbol) && !@variables.include?(showing)
          raise ArgumentError, "#{subject} was told to #{verb} picked by :#{showing}, and no variable has " \
                               "that name. Give it a number first, as `#{showing} = 0`, or correct the name."
        end
        step = showing.is_a?(Symbol) ? DSL::Value.new(self, Build.var_ref(showing), name: showing) : showing
        unless step.is_a?(DSL::Value) && !step.is_a?(DSL::Condition)
          given = step.is_a?(DSL::SpriteHandle) ? step.inspect : step.class
          raise ArgumentError, "#{subject} was told to #{verb} picked by showing: #{given}. showing: needs a " \
                               "number, counting from 0, like showing: step."
        end
        DSL::Value.whole(step)
      end

      # +step+ worked out once and kept, unless it is already a variable. A pick reads its
      # step more than once — the range test, then the pick — and a number made fresh at each
      # read (a roll of the dice) could pass the test as one value and pick as another.
      def kept_step(step)
        return step if step.node.kind == :var_ref

        var(PICKED_POSE_STEP, 0).write_value(step)
      end

      # The row of +rows+ that +step+ picks: a sum where the rows count up by one, a read of a table
      # of them where not. Kept out of the walked methods above, so the pick is not made a copy.
      def pose_row_picked_by(rows, step)
        return step + rows.first if rows.each_cons(2).all? { |a, b| b == a + 1 }

        pose_rows_table(rows)[step]
      end

      # One table of rows for each different order of rows, however many picks use it.
      def pose_rows_table(rows)
        @pose_rows_tables ||= {}
        @pose_rows_tables[rows] ||= begin
          name = Messages::MadeNames.make(:pose_rows, number: @pose_rows_tables.size)
          declare_pinned_table(name, rows, width: rows.max < 128 ? :byte : :half)
        end
      end

      # A `screen :tiled` sprite: the console draws it in hardware. Reserve a name for
      # it, boot its position and visibility, and declare it as a composited object
      # the framework draws each frame (see Builder#wait_vblank). The handle mirrors a
      # software Sprite's, so game code reads the same in either mode — including
      # `facing:` poses, which on hardware swap which of the sprite's uploaded pictures
      # the console draws (the tile data is managed for you).
      def hardware_sprite(name, at:, facing:, frames:, rate:, shown:, hitbox:, over_picture: false)
        poses, facing_dirs, width, height, frames_per_dir = resolve_sprite_art(name, facing, frames)
        poses ||= [name] # a plain sprite is a single-pose object
        # A pose drawn from sprite tiles the game loads has pixels nobody knows while the game is
        # built, so such a sprite is tested for touching by its box (see SpriteTiles).
        hitbox = :full if hitbox.nil? && poses.any? { |pose| @tile_pose_sets.key?(pose) }
        animated_facing = frames_per_dir > 1 # a facing: with a list of frames per direction
        box = collision_box(name: name, images: poses, width: width, height: height, hitbox: hitbox)
        posed = facing || frames # does it choose a pose at run time (a facing or a frame)?
        start_x, start_y = at

        id = (@sprite_seq += 1)
        object_name = :"__obj#{id}"
        pos_x = :"__obj#{id}_x"
        pos_y = :"__obj#{id}_y"
        active = :"__obj#{id}_on"
        pose_var = (:"__obj#{id}_face" if posed) # holds which pose is showing
        frame_var = (:"__obj#{id}_frame" if animated_facing) # animation frame, composed with the facing

        # Boot the hidden state (console RAM isn't zero at power-on): its start
        # position, whether it begins shown, and (if posed) its starting pose.
        start = shown_at_start(shown)
        boot = { pos_x => start_x, pos_y => start_y, active => (start.shown ? 1 : 0) }
        boot[pose_var] = 0 if posed
        boot[frame_var] = 0 if animated_facing
        boot.each do |var_name, value|
          at_boot(Build.set(var_name, DSL::Value.node_for(value)))
          ensure_var(var_name)
        end
        add_sprite_to_part(boot.keys - [frame_var], counted: [frame_var]) # the console draws it from these alone
        # A directional animation cycles the frame (its direction is chosen by `face`);
        # a plain frames: animation cycles the single pose selector.
        if animated_facing
          register_animation(frame_var, rate, frames_per_dir)
        elsif frames
          register_animation(pose_var, rate, poses.length)
        end

        # The pose selector. A plain sprite always shows pose 0. A facing or frames
        # sprite shows the pose its selector holds. A directional animation composes
        # both: pose = direction * frames_per_direction + frame.
        pose = if animated_facing
                 Build.binop(:+, Build.binop(:*, Build.var_ref(pose_var), Build.int(frames_per_dir)),
                             Build.var_ref(frame_var))
               elsif posed
                 Build.var_ref(pose_var)
               else
                 Build.int(0)
               end
        object_node = Build.object(object_name, poses: poses, pose: pose,
                                                x: Build.var_ref(pos_x), y: Build.var_ref(pos_y),
                                                active: gated_by_scene(Build.var_ref(active)),
                                                scene: declaring_scene, declared: name, over_picture: over_picture)
        record(object_node)
        show_each_time_if(start.test, active) if start.test
        handle = DSL::HardwareSprite.new(self, object_name: object_name, object_node: object_node, x: pos_x, y: pos_y,
                                          active: active, hitbox: box, poses: poses, pixel_perfect: hitbox.nil?,
                                          facing_var: pose_var, facing_dirs: facing_dirs,
                                          frame_var: frame_var, frames_per_dir: frames_per_dir)
        @hw_sprites << handle
        @sprite_objects << object_name
        handle
      end

      # Work out a sprite's collision box — the rectangle `overlaps?` and `blocked_by`
      # test — as [x, y, w, h] relative to the sprite's top-left. By default it's the
      # box around the sprite's visible pixels (union of every pose, so it stays put as
      # the sprite animates), which trims the wasted transparent margin so a hit isn't
      # a pixel or two of empty space early. It's still a rectangle, though — it doesn't
      # follow a round or concave outline. `hitbox:` overrides it: `:full` for the whole
      # image (the old behaviour), an Integer to shrink the whole image by that many
      # pixels on every side, or an explicit `[x, y, w, h]`.
      def collision_box(name:, images:, width:, height:, hitbox:)
        case hitbox
        when nil then visible_bounds_union(images)
        when :full then [0, 0, width, height]
        when Integer then inset_box(name: name, width: width, height: height, by: hitbox)
        when Array then explicit_hitbox(name, hitbox)
        else
          raise ArgumentError,
                "sprite :#{name} hitbox: must be :full, a number of pixels to shrink each side, or [x, y, w, h]. " \
                "Got #{hitbox.inspect}."
        end
      end

      # The smallest box covering the visible pixels of every one of +images+ (a plain
      # sprite has one, a posed/animated one has several) — so the collision box holds
      # still while the picture changes.
      def visible_bounds_union(images)
        boxes = images.map { |img| @image_bounds[img] || [0, 0, *@images[img]] }
        left = boxes.map { |x, _, _, _| x }.min
        top = boxes.map { |_, y, _, _| y }.min
        right = boxes.map { |x, _, w, _| x + w }.max
        bottom = boxes.map { |_, y, _, h| y + h }.max
        [left, top, right - left, bottom - top]
      end

      def inset_box(name:, width:, height:, by:)
        if by.negative? || (2 * by) >= width || (2 * by) >= height
          raise ArgumentError,
                "sprite :#{name} hitbox: #{by} is too large. It shrinks a #{width}x#{height} sprite to nothing. " \
                "Use a smaller inset, under #{[width, height].min / 2}."
        end
        [by, by, width - (2 * by), height - (2 * by)]
      end

      def explicit_hitbox(name, box)
        ok = box.length == 4 && box.all? { |n| n.is_a?(Integer) } &&
             box[0] >= 0 && box[1] >= 0 && box[2].positive? && box[3].positive?
        return box if ok

        raise ArgumentError,
              "sprite :#{name} hitbox: must be [x, y, w, h]. x and y must be 0 or more. w and h must be more than 0. Got #{box.inspect}."
      end

      # "sprite :ship", as a message starts to speak of one, or for a pool an Array of Structs made
      # the name the game wrote: "The Array `drops`".
      private def art_subject_words(subject, name)
        return "#{subject} :#{name}" unless subject == "pool" && collections_from_arrays.key?(name)

        pool_words(name, opening: true)
      end

      # Work out a sprite's poses and size. An animation (+frames+) is a list of
      # same-size images the framework cycles, with no manual facing (empty dirs). A
      # faceted sprite (+facing+) has one image per direction, and facing_dirs maps
      # each direction to its index. A directional animation gives each direction a list
      # of frames (facing: { left: [:l1, :l2], ... }): the frames flatten in direction
      # order, so pose = direction * frames_per_direction + frame. A plain sprite is a
      # single named image. Returns [poses, facing_dirs, width, height, frames_per_dir].
      #
      # +subject+ is what the thing being resolved is called in an error — "sprite" here,
      # "pool" where a pool asks the same question of the same art (Composition#pool_art!).
      def resolve_sprite_art(name, facing, frames = nil, subject: "sprite")
        if frames
          poses, width, height = pose_images!(name, "animation frame", frames, subject)
          return [poses, {}, width, height, 1]
        end
        unless facing
          width, height = @images[name] || raise(ArgumentError,
                "#{art_subject_words(subject, name)} needs an image named :#{name}. Define the image first with `image :#{name}, ...`.")
          return [nil, nil, width, height, 1]
        end
        return resolve_directional_frames(name, facing, subject) if facing.values.any? { |v| v.is_a?(Array) }

        poses, width, height = pose_images!(name, "facing image", facing.values, subject)
        [poses, facing.keys.each_with_index.to_h, width, height, 1]
      end

      # A directional animation: each direction is a list of the same number of frames.
      # The frames flatten in direction order (all of :left, then all of :right, ...), so
      # a pose index of direction * frames_per_direction + frame lands on the right
      # picture. facing_dirs maps each direction to its 0-based row.
      def resolve_directional_frames(name, facing, subject = "sprite")
        unless facing.values.all? { |v| v.is_a?(Array) }
          raise ArgumentError,
                "#{art_subject_words(subject, name)} facing: gives some directions a list of frames and some a single image. " \
                "Give every direction the same shape: a list of frames each, or a single image each."
        end
        per_dir = facing.values.map(&:length).uniq
        unless per_dir.size == 1
          raise ArgumentError,
                "#{art_subject_words(subject, name)} facing: needs the same number of frames in every direction. " \
                "Got #{facing.transform_values(&:length).inspect}."
        end
        if per_dir.first < 2
          raise ArgumentError,
                "#{art_subject_words(subject, name)} facing: has one frame per direction, so it is not an animation. " \
                "For a still pose per direction, give a single image: facing: { left: :img_l, right: :img_r }."
        end

        poses, width, height = pose_images!(name, "facing frame", facing.values.flatten, subject)
        [poses, facing.keys.each_with_index.to_h, width, height, per_dir.first]
      end

      # Resolve a list of image names to [names, width, height], insisting each is
      # defined (poses swap in place — a facing pose or an animation frame). +kind+ names
      # them in the error. Shared by facing: and frames:.
      #
      # The poses need not be one size. Every pose's top-left corner sits at the sprite's
      # place, so a pose larger than another reaches further right and down, and art cut
      # to what each frame draws (a picture of pieces, each at its offset from one corner)
      # keeps its own sizes rather than being padded to the largest. The size returned is
      # the box every pose fits in.
      def pose_images!(name, kind, images, subject = "sprite")
        refuse_nil_picture!("#{art_subject_words(subject, name)} #{kind}", images)
        sizes = images.map do |img|
          @images[img] || raise(ArgumentError,
                "#{art_subject_words(subject, name)} #{kind} :#{img} is not defined. Define the image first with `image :#{img}, ...`.")
        end
        [images, sizes.map(&:first).max, sizes.map(&:last).max]
      end

      # Guard the animation options up front: a sprite's pose comes from exactly one
      # of facing:/frames:/frames_from: (so not two at once), an animation needs at
      # least two frames to cycle, and it needs a positive rate (frames-per-step).
      # Friendly errors, not silence. By here frames_from: has already become frames.
      def validate_animation!(name, facing, frames, rate, frames_from: nil, subject: "sprite")
        if facing && frames
          drove = frames_from ? "frames_from:" : "frames:"
          raise ArgumentError,
                "#{art_subject_words(subject, name)} has both facing: and #{drove}. They both set the pose. Use only one."
        end

        # A directional animation (facing: with a list of frames per direction) cycles
        # its frames, so it needs a rate the same way a plain frames: animation does.
        if facing && facing.values.any? { |v| v.is_a?(Array) && v.length >= 2 }
          return if DSL::Whole.positive?(rate)

          raise ArgumentError,
                "#{art_subject_words(subject, name)} needs a positive rate: (how many game frames each picture is shown). Got #{Messages::PlainWords.words_for_given(rate)}."
        end
        return unless frames

        source = frames_from ? "frames_from: needs a sheet of at least two frames" : "frames: needs a list of at least two images to cycle, for example frames: [:step1, :step2]"
        unless frames.is_a?(Array) && frames.length >= 2
          raise ArgumentError, "#{art_subject_words(subject, name)} #{source}"
        end
        return if DSL::Whole.positive?(rate)

        raise ArgumentError,
              "#{art_subject_words(subject, name)} needs a positive rate: (how many frames each picture is shown). Got #{Messages::PlainWords.words_for_given(rate)}."
      end

      # Refuse a second pose source alongside from_aseprite: (they all set the sprite's
      # pictures, so only one makes sense).
      def reject_other_pose_sources!(name, facing:, frames:, frames_from:, facing_from:)
        other = { "facing:" => facing, "frames:" => frames,
                  "frames_from:" => frames_from, "facing_from:" => facing_from }.find { |_, value| value }
        return unless other

        raise ArgumentError,
              "Sprite :#{name} has both from_aseprite: and #{other.first}. They both set the sprite's pose. Use only one."
      end

      # Turn a frame's duration (milliseconds) into a whole number of game frames (the
      # console runs at about 60 a second), at least 1 so a very fast frame still advances.
      def duration_frames(ms)
        [((ms * 60.0) / 1000).round, 1].max
      end

      # Set up the runtime state a named-clip sprite needs and boot it playing the first
      # clip. The frame timer cycles the frame within the current clip's length — a variable
      # play() rewrites to switch clips — and holds each frame for its own duration, read at
      # run time from a hidden list of per-frame holds indexed by the pose showing now. So a
      # frame the artist held longer plays longer. Returns the variables the sprite draws and
      # play() rewrites: [offset, length, frame].
      def setup_clip_animation(id, clips, durations)
        off = :"__clip#{id}_off"
        len = :"__clip#{id}_len"
        frame = :"__clip#{id}_frame"
        tick = :"__clip#{id}_tick"
        holds = :"__clip#{id}_holds" # a list of each pose's hold, in game frames
        first = clips.values.first
        { off => first[:off], len => first[:len], frame => 0, tick => 0 }.each do |var, value|
          at_boot(Build.set(var, Build.int(value)))
          ensure_var(var)
        end
        add_sprite_to_part([off, len], counted: [frame, tick]) # a new game plays its clip from the start
        at_boot(Build.list_new(holds, durations.length))
        durations.each { |hold| at_boot(Build.list_push(holds, hold)) }
        # The rate is the current pose's own hold: the pose (offset + frame) looked up in the
        # holds list. `frames` (the wrap) is the clip's length variable.
        rate = Build.list_get(holds, Build.binop(:+, Build.var_ref(off), Build.var_ref(frame)))
        @animations << { pose: frame, tick: tick, rate: rate, frames: len }
        [off, len, frame]
      end

      # A software (bitmap) sprite driven by named animation clips: +poses+ is every frame,
      # +clips+ maps a name to { off:, len: }, and +durations+ is each frame's hold. Tool-
      # agnostic — it takes what an importer produced (Aseprite today; another tool would add
      # its own #import_* adapter and reuse this). Its pose is the current clip's offset plus
      # the frame within it, and play() switches clips.
      def clip_sprite(name, at:, poses:, clips:, durations:, width:, height:, shown:, hitbox:)
        box = collision_box(name: name, images: poses, width: width, height: height, hitbox: hitbox)
        start_x, start_y = at
        id = (@sprite_seq += 1)
        pos_x = :"__spr#{id}_x"
        pos_y = :"__spr#{id}_y"
        old_x = :"__spr#{id}_ox"
        old_y = :"__spr#{id}_oy"
        active = :"__spr#{id}_on"
        buffer = :"__spr#{id}_under"

        start = shown_at_start(shown)
        place = place_at_start({ pos_x => start_x, pos_y => start_y })
        start_x, start_y = place.x, place.y
        { pos_x => start_x, pos_y => start_y, old_x => start_x, old_y => start_y, active => (start.shown ? 1 : 0) }.each do |var, value|
          at_boot(Build.set(var, DSL::Value.node_for(value)))
          ensure_var(var)
        end
        off, len, frame = setup_clip_animation(id, clips, durations)

        record(Build.backing_buffer(buffer, width:, height:, restored_only_after_save: true))
        handle = DSL::Sprite.new(self, x: pos_x, y: pos_y, old_x: old_x, old_y: old_y,
                                  active: active, buffer: buffer, hitbox: box, pixel_perfect: hitbox.nil?,
                                  name: name, image: nil, poses: poses, facing_dirs: {},
                                  clips: clips, clip_off_var: off, clip_len_var: len, frame_var: frame,
                                  layer: current_layer, source: caller_source_location,
                                  **sprite_painting_state(id))
        emit_first_run(handle, place.first_run, start.test) if place.first_run || start.test
        add_sprite_to_part([pos_x, pos_y], painted: Parts::SpriteShown.new(sprite: handle, shown: start.shown))
        declare_software_sprite(handle, start.shown)
      end

      # The variable every scene writes as its body ends, saying it was the last one to run.
      SCENE_UP = :__scene_up  # :nodoc:

      # What a software sprite keeps to know when it may be painted and when it has pixels to
      # put back, as the arguments its handle takes.
      #
      # Every sprite keeps a variable saying whether it is on the picture, which starts at
      # "no". Being shown is not the same thing: a sprite the game cleared the screen under is
      # still shown and is not on the picture, and what it remembers is a square of the
      # picture that went (see #finalize_sprite_clears).
      #
      # A sprite declared inside a routine is not painted where it is declared. One declared
      # above the loop is, one time, and the repaint before each frame takes it from there. A
      # routine's body — a scene's, most of all — is built after the loop and runs every pass,
      # so painting there would paint every pass, each time over the last copy with nothing to
      # rub that copy out: a trail. Such a sprite is painted by the repaint alone.
      #
      # A scene's sprite waits for two things besides being shown. Its scene has to be the one
      # the game is in, which is what makes it the scene's. And its scene's body has to have
      # been the last scene body to run: the frame a scene takes over, the picture is still
      # the last scene's, and a scene on another kind of screen has not even switched the
      # display yet — so a sprite painted then would remember pixels that are about to be
      # replaced and put them back over the new picture a frame later. Waiting one pass gives
      # the scene its turn to paint first.
      def sprite_painting_state(id)
        painted = :"__spr#{id}_drawn"
        at_boot(Build.set(painted, Build.int(0)))
        ensure_var(painted)
        { painted: painted, scene: @building_scene, painted_while: scene_painting_tests }
      end

      # The variables a sprite declared in the scene being built waits on, each with the value
      # it must hold; none for a sprite declared anywhere else.
      def scene_painting_tests
        return [] unless @current_scene_gate

        [@current_scene_gate, [SCENE_UP, scene_number(@building_scene)]]
      end

      # The number a scene writes to mark that its body was the last to run. Nought is no scene yet.
      def scene_number(name)
        @scene_numbers[name] ||= @scene_numbers.size + 1
      end

      # What a `shown:` gives: +shown+, whether the sprite starts shown, and +test+, the test its
      # line reads as it runs, or nil.
      ShownAtStart = Data.define(:shown, :test) # :nodoc:

      # Is the line being recorded one the game runs: in the loop, a scene or a `func`?
      def recording_line_game_runs? = !!(@building_routine || recording_in_game_loop?)

      # Where a painted sprite's place starts: +x+ and +y+ for power-on, and +first_run+, the
      # variables of the place each with the number its line sets as it first runs, or nil.
      PlaceAtStart = Data.define(:x, :y, :first_run) # :nodoc:

      # +place+ is the variables of a painted sprite's place, across and then down, each with its
      # number in `at:`.
      def place_at_start(place)
        first_run = first_run_place(place)
        across, down = first_run ? [0, 0] : place.values
        PlaceAtStart.new(x: across, y: down, first_run: first_run)
      end

      # +place+, the variables of a painted sprite's place each with its number in `at:`, where the
      # line is to set them as it first runs: a line the game runs, handed a number the game works
      # out. Nil where power-on can set them.
      def first_run_place(place)
        place if recording_line_game_runs? && place.each_value.any? { |number| DSL::Value.fixed_number(number).nil? }
      end

      # A sprite whose line reads a test as it runs starts hidden (#sprite_handle). A `shown:` in
      # setup is passed on as it is.
      def shown_at_start(shown)
        runs = recording_line_game_runs?
        return ShownAtStart.new(shown: false, test: shown) if shown.is_a?(DSL::Condition) && runs

        ShownAtStart.new(shown: shown, test: nil)
      end

      # What the line of the painted sprite +handle+ does the first time it runs: sets +place+, the
      # sprite's place where power-on could not (#first_run_place), and shows it where +test+
      # holds. Each may be nil. A new game does it again.
      def emit_first_run(handle, place, test)
        made = handle.made_variable
        start_at_boot(made, 0)
        add_sprite_to_part([made])
        block = Build.if_(Build.binop(:==, Build.var_ref(made), Build.int(0)))
        handle.first_run_block = block
        places_set_on_first_run.merge(place.keys) if place
        push_container(block) do
          record(Build.set(made, Build.int(1)))
          place&.each { |name, number| handle.add_first_run_place_node(record(Build.set(name, DSL::Value.node_for(number)))) }
          test&.record_branch { record(Build.set(handle.shown_variable, Build.int(1))) }
        end
        # The repaint and a `show` leave it off the picture until the line has given it a place.
        handle.wait_to_paint(made, 1) if place
      end

      # Has the line of +handle+ set +place+ as it first runs, where the line was recorded
      # without: a scene or `func` read ahead handed it plain numbers, and the walk that stays
      # hands it numbers the game works out (RubyCompiler::Rehearsal).
      def emit_late_first_run_place(handle, place)
        block = handle.first_run_block
        return emit_first_run(handle, place, nil) unless block

        # The line reads a test in `shown:`, so it has its statements for the first run already.
        places_set_on_first_run.merge(place.keys)
        place.each do |name, number|
          node = Build.set(name, DSL::Value.node_for(number))
          block.add_child(node)
          note_later_reader(node)
          handle.add_first_run_place_node(node)
        end
        handle.wait_to_paint(handle.made_variable, 1)
      end

      # Show the sprite the console draws, whose variable for it is +active+, where +test+ holds,
      # and hide it where not, each time its line runs.
      def show_each_time_if(test, active)
        test.record_branch { record(Build.set(active, Build.int(1))) }
            .else { record(Build.set(active, Build.int(0))) }
        (@shown_by_test ||= Set.new) << active
      end

      # Remember a software sprite, and paint it where it is declared when that is a place
      # that runs one time (see #sprite_painting_state for the sprite that is not). One declared in
      # the game loop is painted there only while it is off the picture (SpritesInLoop).
      def declare_software_sprite(handle, shown)
        refuse_sprite_behind_shared_level!("A sprite", handle.layer) if handle.layer
        @sprites << handle
        if @building_routine || @scene_setup
          @routine_sprites << handle
        elsif recording_in_game_loop?
          loop_sprites << handle
          handle.paint_where_made
        elsif shown
          handle.draw_initial
        end
        handle
      end

      # Every software sprite, back to front: the one order they are painted in, wherever that is,
      # and turned round the one they are rubbed out in. A sprite remembers the pixels of those
      # behind it, so any two places that disagree on the order leave a piece of one on the
      # picture. So it is worked out over all of them, and a place that paints only some takes
      # those out of it: where some sprites name no layer, ordering just the some can give
      # another order (IR::Stacking).
      def sprites_back_to_front = IR::Stacking.order_by_stack(@sprites, @layer_stack, &:layer)

      # Make each sprite painted where it is declared go behind the ones already on the picture
      # that its layer puts in front of it. Those are taken off, front first, and drawn again
      # over it, back to front. Painted straight over them, it would remember their pixels, and
      # the first repaint, which rubs out front to back, would put those back for good.
      #
      # A game whose layers follow the order its sprites are declared in has none of this.
      #
      # It is done here because a sprite declared later, a scene's too, can change which of two
      # earlier ones is in front.
      def finalize_first_paints
        order = sprites_back_to_front
        @sprites.each_with_index do |sprite, nth|
          painted = sprite.first_paint or next
          in_front = order.drop(order.index(sprite) + 1) & @sprites.take(nth)
          next if in_front.empty?

          insert_beside(painted.first, 0, in_front.reverse.map(&:lift_node))
          insert_beside(painted.last, 1, in_front.map(&:put_back_in_front_node))
        end
      end

      # Put +nodes+ into the program next to +node+: before it for +offset+ 0, after it for 1.
      def insert_beside(node, offset, nodes)
        siblings = node.parent&.children
        at = siblings&.index { |each| each.equal?(node) } or return

        nodes.each { |each| each.parent = node.parent }
        siblings.insert(at + offset, *nodes)
      end

      # Put the two repaint passes at every frame boundary: every sprite rubbed out from where
      # it was, front to back, then every sprite drawn where it is, back to front (see
      # ControlFlow#emit_frame_boundary for why two passes and why in opposite orders).
      #
      # It is done here rather than as the boundary is written because the sprites declared
      # in the loop's body and inside routines are only known now, and a sprite in a scene has to
      # take its place in the same two passes as one declared above the loop — two sprites rubbed
      # out at different moments would each put back pixels of the other where they overlap.
      #
      # Called first of the passes that put work at the boundary: each of those inserts
      # straight after the wait, so they land in front of this, as they did when the repaint
      # was written with the boundary.
      def finalize_sprite_repaints
        order = sprites_back_to_front
        @sprite_repaints.each do |wait_node, declared|
          container = wait_node.parent
          at = container&.children&.index(wait_node)
          next unless at

          painted = order & (declared + @routine_sprites + loop_sprites)
          # Only these statements are marked as the repaint: a scene's own that rub sprites out
          # are statements of their own. A boundary written before some sprite is declared draws
          # fewer of them and leaves another picture than the rest, so it goes unmarked.
          rubs = painted.reverse.map(&:erase_node)
          draws = painted.map(&:draw_node)
          if painted.size == @sprites.size
            rubs.each { |node| node.sprite_repaint = :rub_out }
            draws.each { |node| node.sprite_repaint = :draw }
          end
          (rubs + draws).each_with_index do |node, offset|
            container.children.insert(at + 1 + offset, node)
            node.parent = container
          end
        end
      end

      # The variable every scene writes as its body ends, marking whether it draws on a screen
      # the game paints into (1) or one drawn from tiles (0).
      PAINTED_SCREEN_UP = :__painted_screen_up  # :nodoc:

      # Hand the picture from one scene's sprites to the next's, for a game with software
      # sprites declared inside scenes. Two statements go into every scene's routine.
      #
      # LAST, it marks that its body ran (see #sprite_painting_state for what waits on that).
      #
      # FIRST, it takes the other scenes' sprites off the picture. The repaint already does
      # that when a scene changes the state from inside its own body: by the next boundary the
      # old scene is not the one the game is in, and its sprites are rubbed out and not drawn
      # again. What it cannot see is a state changed between the boundary and the scene — a
      # button test at the top of the game loop — where the old scene's sprites were drawn
      # again a moment before the new scene's first pass. So the new scene rubs them out
      # itself, before it paints anything. A scene on a screen drawn from tiles only forgets
      # them: the display was replaced as it took over, and what those sprites remember
      # belongs to the picture that went with it.
      #
      # The sprites every scene shows — declared above the loop, or inside a `func` — need
      # the same care in a game where some scene, or a `screen` line of the setting up, has a
      # screen drawn from tiles. Such a sprite is painted into a picture, and a tiled scene has
      # none: the memory a painted screen keeps its
      # pixels in is where a tiled one keeps its tile pictures, so painting the sprite there
      # writes a sprite's worth of pixels over the tiles. So each scene also marks which kind
      # of screen it draws on, those sprites wait for a painted one, and a tiled scene forgets
      # them as it starts. A game whose scenes are all painted has none of this.
      def finalize_scene_sprite_handover
        owned = @routine_sprites.select(&:scene)
        changes = setup_screen_changes
        tiles = changes.any? { |line| IR::SceneHandover.tiles?(line.mode) } ||
                !@scene_gates.each_key.all? { |name| painted_screen?(name) }
        shared = tiles ? @sprites - owned : []
        return if owned.empty? && shared.empty?

        start_at_boot(SCENE_UP, 0) if owned.any?
        if shared.any?
          # The console starts on a painted screen, and the setting up changes it where it says.
          on_tiles = changes.empty? && IR::SceneHandover.tiles?(@default_screen_mode || :bitmap)
          start_at_boot(PAINTED_SCREEN_UP, on_tiles ? 0 : 1)
          shared.each { |sprite| sprite.wait_to_paint(PAINTED_SCREEN_UP, 1) }
          changes.each { |line| mark_screen_change(line, shared) }
        end
        routines = @program.children.select { |node| node.kind == :func }.to_h { |func| [func.name, func] }
        @scene_gates.each_key do |name|
          routine = routines[name] or next

          taken_down = sprites_taken_down_by(name, owned, shared)
          taken_down.each { |node| node.parent = routine }
          routine.children.unshift(*taken_down)
          routine.add_child(Build.set(SCENE_UP, Build.int(scene_number(name)))) if owned.any?
          routine.add_child(Build.set(PAINTED_SCREEN_UP, Build.int(painted_screen?(name) ? 1 : 0))) if shared.any?
        end
      end

      # The `screen` lines of the setting up that change between a painted screen and one of
      # tiles, in the order they run.
      def setup_screen_changes
        tiles = false
        setting_up = @program.children.reject { |node| node.kind == :func || node.kind == :loop }
        setting_up.flat_map { |node| node.walk.select { |line| line.kind == :screen } }.select do |line|
          was = tiles
          tiles = IR::SceneHandover.tiles?(line.mode)
          was != tiles
        end
      end

      # After +line+, mark which kind of screen is up, so the sprites painted into a picture wait
      # for a painted one. A screen of tiles replaces the picture they remember, so they forget it.
      def mark_screen_change(line, shared)
        tiles = IR::SceneHandover.tiles?(line.mode)
        marks = tiles ? shared.map(&:forget_painting_node) : []
        marks << Build.set(PAINTED_SCREEN_UP, Build.int(tiles ? 0 : 1))
        siblings = line.parent.children
        at = siblings.index { |node| node.equal?(line) }
        marks.each { |mark| mark.parent = line.parent }
        siblings.insert(at + 1, *marks)
      end

      # The statements +scene+ starts with to take off the picture what is not its to show:
      # on a painted screen the other scenes' sprites, front first, each putting back what it
      # covered, behind the sprites every scene shows (SpritesInTurn#finalize_sprite_changes); on a
      # screen drawn from tiles every software sprite, forgotten where it stood.
      def sprites_taken_down_by(scene, owned, shared)
        others = owned.reject { |sprite| sprite.scene == scene }
        return (others + shared).map(&:forget_painting_node) unless painted_screen?(scene)

        (sprites_back_to_front & others).reverse.map(&:leave_with_scene_node)
      end

      # Declare a hidden variable that starts the game holding +value+.
      def start_at_boot(name, value)
        at_boot(Build.set(name, Build.int(value)))
        ensure_var(name)
      end

      # Whether +scene+ draws on a screen the game paints into, where a software sprite's
      # remembered pixels can be put back.
      def painted_screen?(scene)
        !IR::SceneHandover.tiles?(@scene_screens[scene] || :bitmap)
      end

      # After the game clears the whole screen, no sprite is on the picture, and each is told so
      # straight after the clear.
      #
      # A sprite puts back what it covered before it is drawn again. A clear replaces what it
      # covered, so those pixels are a square of the picture that went, and putting them back
      # stamps that square on the new field where the sprite stood — for good, since the
      # sprite then remembers the square as its background. A new round and a change of scene
      # both clear the screen with sprites on it, so this is the ordinary case and not a rare
      # one. Told it is off the picture, a sprite puts nothing back, and the repaint before
      # the next frame draws it over whatever the game painted after the clear — so a wall
      # drawn on the fresh field where the sprite stands is what the sprite remembers.
      #
      # A fill whose place and size are written to cover the whole screen replaces the picture
      # just as a clear does, so it counts as one (IR::WholeScreen.covers_screen?). One whose
      # numbers the game works out as it runs does not, whatever they come to.
      #
      # A clear inside an `inside` block clears that area and no more. A sprite outside it is
      # still on the picture, so that clear is left alone. A sprite inside it is the same
      # mistake as painting over a sprite by hand, and is not caught here.
      #
      # It costs a store per sprite at each clear, two for one made in the game loop, and nothing on
      # a frame without one.
      def finalize_sprite_clears
        return if @sprites.empty?

        whole_screen_clears.each do |clear|
          container = clear.parent
          at = container.children.index(clear)
          @sprites.flat_map(&:forget_after_clear_nodes).each_with_index do |node, offset|
            container.children.insert(at + 1 + offset, node)
            node.parent = container
          end
        end
      end

      # Every statement in the program that replaces the whole picture — a `clear_screen`, or a
      # fill written to cover the screen — and is not held to an area by an `inside` block.
      def whole_screen_clears
        screen = @program.described_console.screen_size
        @program.walk.select do |node|
          next false unless IR::WholeScreen.covers_screen?(node, screen)

          holder = node.parent
          holder = holder.parent while holder && holder.kind != :inside
          holder.nil?
        end
      end

      # A hardware (tiled) sprite driven by named animation clips — the console composites
      # it. Tool-agnostic, the same clip model as #clip_sprite; the object's pose is the
      # current clip's offset plus the frame within it.
      def clip_hardware_sprite(name, at:, poses:, clips:, durations:, width:, height:, shown:, hitbox:, over_picture: false)
        box = collision_box(name: name, images: poses, width: width, height: height, hitbox: hitbox)
        start_x, start_y = at
        id = (@sprite_seq += 1)
        object_name = :"__obj#{id}"
        pos_x = :"__obj#{id}_x"
        pos_y = :"__obj#{id}_y"
        active = :"__obj#{id}_on"

        start = shown_at_start(shown)
        { pos_x => start_x, pos_y => start_y, active => (start.shown ? 1 : 0) }.each do |var, value|
          at_boot(Build.set(var, DSL::Value.node_for(value)))
          ensure_var(var)
        end
        add_sprite_to_part([pos_x, pos_y, active]) # the console draws it from these alone
        off, len, frame = setup_clip_animation(id, clips, durations)

        pose =Build.binop(:+, Build.var_ref(off), Build.var_ref(frame)) # clip start + frame within it
        object_node = Build.object(object_name, poses: poses, pose: pose,
                                                x: Build.var_ref(pos_x), y: Build.var_ref(pos_y),
                                                active: gated_by_scene(Build.var_ref(active)),
                                                scene: declaring_scene, declared: name, over_picture: over_picture)
        record(object_node)
        show_each_time_if(start.test, active) if start.test
        handle = DSL::HardwareSprite.new(self, object_name: object_name, object_node: object_node, x: pos_x, y: pos_y,
                                          active: active, hitbox: box, poses: poses, pixel_perfect: hitbox.nil?,
                                          facing_dirs: {},
                                          clips: clips, clip_off_var: off, clip_len_var: len, frame_var: frame)
        @hw_sprites << handle
        @sprite_objects << object_name
        handle
      end

      # Register a flipbook so Builder#wait_vblank advances it every frame: a hidden
      # tick counter, cleared at boot, steps the pose selector to the next frame once
      # every +rate+ frames and wraps at the end. The whole timer is managed here.
      def register_animation(pose_var, rate, frame_count)
        tick = :"#{pose_var}_tick"
        at_boot(Build.set(tick, Build.int(0)))
        ensure_var(tick)
        add_sprite_to_part([], counted: [tick])
        @animations << { pose: pose_var, tick: tick, rate: rate, frames: frame_count }
      end
    end
  end
end
