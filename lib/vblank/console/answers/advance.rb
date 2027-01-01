# frozen_string_literal: true

module VBlank
  module Console
    module Answers
      # What every verb does on a Game Boy Advance (Console::Answers says what an answer is).
      #
      # Every verb works: the verbs were written for the Advance first, and its hardware does all of
      # them. The table is written out all the same, so the Advance answers the same question every
      # console does, the build asks every console alike, and a verb added to the builder is decided
      # for the Advance as deliberately as for the others. What a verb does here is its group file's
      # to say (.claude/dsl/), so most answers say only that.
      module Advance
        extend Answers

        PAGE = ".claude/dsl/game-boy-advance.md"

        # What a verb with nothing more to say answers.
        PLAIN = "as its group file says."

        ANSWERS = Ractor.make_shareable({
          # --- building, the screen and settings ---
          screen: works("`screen :bitmap, pixel_size: 2` shows each pixel of the game's 120×80 picture as a " \
                        "square of four. The console draws the painted screen through a background that can " \
                        "resize. It shows that background bigger, and the build copies nothing. " \
                        "`shown_rows:` is refused: a Game Boy Advance can write its painted screen at any " \
                        "time, so rows that do not show give it no more time. To give up rows on a Super " \
                        "Nintendo only, write `shown_rows:` when `built_for?(:snes)` is true.", limits: [
            refused_part(:given_up_rows,
                         "it can write its painted screen at any time, so rows that do not " \
                         "show give it no more time. To fix this, take out `shown_rows:`, or " \
                         "give it only to a Super Nintendo (`built_for?(:snes)`).",
                         because: :hardware,
                         source: "GBATEK, \"LCD VRAM Overview\"")
          ]),
          setting: works, feature?: works, built_for_computer?: works("false on a cartridge."),
          console: works,
          built_for?: works("true when asked about :gba."),
          screen_width: works("240 on a Game Boy Advance. 120 with `pixel_size: 2`. 160 on a game built with " \
                              "`variants: { gba: :color_screen }`, which is laid out for a Game Boy Color."),
          screen_height: works("160 on a Game Boy Advance. 80 with `pixel_size: 2`. 144 with " \
                               "`variants: { gba: :color_screen }`."),
          border: works("with `variants: { gba: :color_screen }`, the build shows the game's 160×144 screen at " \
                        "its own size in the middle of the screen, and the border fills the 40 columns at each " \
                        "side and the 8 rows above and below. Without `border`, the build draws a border of its " \
                        "own. A fade or a tint does not change the border, and `hide_sprites` does not hide it. " \
                        "A status bar is in the game's screen. That build does not make a light, a fade held " \
                        "to a rectangle or under a layer, a background bent row by row or one that turns, " \
                        "`pixelate` or `read_scanline` yet, and refuses each. It gives the game 32 fewer " \
                        "sprites, which draw the border. Without the variant, `border` does nothing."),
          wait_vblank: works, halt: works, debug_halt: works,
          game_loop: works("What the game loop draws on a painted screen is built for the game's own screen. " \
                           "A scene can put up a screen of another kind, and that drawing does not show there. " \
                           "The build warns of such a line."), once_a_frame: works, frames_since_power_on: works, hold_frame: works, each_pass: works,
          every: works, after: works, repeat: works, timer: works,

          # --- drawing on a painted screen ---
          pixel: works, fill_rect: works, draw_rect_at: works, draw_column_at: works,
          clear_screen: works, inside: works, grid: works, camera: works, redraw_on_change: works,
          place: works, viewer: works, screen_spot: works, change_picture: works,
          draw_place: works("on `screen :bitmap, tear_free: true` only. The processor turns each point and " \
                            "fills each face a pixel at a time. Each `perspective:` setting is made. Shapes drawn " \
                            "with `at:` or `facing:`, one after another, are drawn farthest first, and that " \
                            "takes processor time. If the game knows the order, give `sorted: false`.", limits: [
            refused_part(:see_through_faces,
                         "this build does not make a see-through face yet. To fix this, remove " \
                         "`transparency:`, `shows:` and `shows_behind:` from the face.", because: :not_made)
          ]),
          shading: works("the processor finds each lit pixel's colour in a table the build makes from the " \
                         "shading, one load a pixel. Each pixel is the colour the shading gives, exactly."),
          sunlight: works("the build works out the colours of each lit side. A colour is darkened in eight steps. " \
                          "A colour of the light tints the sides. Where the game also draws a shape's own " \
                          "colour elsewhere, a tinted side takes one more of the screen's colours."),
          fog: works("on `screen :bitmap, tear_free: true`, as `draw_place` is. Each face fades as one, by " \
                     "the fog at its middle. To make a long floor fade smoothly, make it of shorter faces. The " \
                     "fog needs colors between each color and the fog's color. Where the screen has few colors " \
                     "left for them, the build warns you."),

          # --- fades, tints and screen effects ---
          fade: works("`fade ..., by:` and `back_by:` move each of red, green and blue by the same " \
                      "number of its 31. They are refused in a game with a plain `screen :bitmap`, which " \
                      "keeps a colour in every pixel. `screen :bitmap, tear_free: true` takes them."),
          tint: works, fade_in: works, fade_out: works, flash_screen: works, fade_level: works,
          shake_screen: works, pixelate: works, pixelate_in: works, pixelate_out: works, pixelate_size: works,
          spotlight: works, iris_in: works, iris_out: works, iris_shut?: works, pulse: works,
          camera_follows: works,

          # --- pictures and sprites ---
          image: works,
          color: works, rgb: works, rgb8: works, colors: works,
          recolor: works("a background that draws with more than one list the game changes has one group " \
                       "of 16 background colors for each of those lists. When a list changes, the build " \
                       "copies its colors into that group."),
          colors_in_use: works, colors_name_of: works, color_walk: works, mirror: works, upside_down: works, blit: works,
          sprite: works("a sprite with `over_picture: true` on a painted screen is the console's own " \
                      "sprite. The painted picture uses half of the sprites' memory, so their pictures " \
                      "have 16K, not 32K.", limits: [
            refused_part(:pose_lists,
                         "this build draws all the pictures of one sprite from one list of colors. Use one sprite for the pictures of each list.", because: :not_made)
          ]),
          draw_in_order: works, hide_sprites: works, picture_groups: works, pool: works, box: works,

          # --- backgrounds and layers ---
          tiles: works, canvas: works, tile_pictures: works, sprite_tiles: works,
          layers: works("`subtract: true` is refused: an Advance's display can add a layer to what is behind it, " \
                        "and can make the whole picture darker or brighter. It cannot take what is behind a layer " \
                        "away from the layer. " \
                        "A see-through layer cannot hold a background and a sprite on one screen. The display " \
                        "mixes a see-through sprite with one thing behind it, not two. Over the layer's own " \
                        "background, the sprite cannot also show what is behind the layer. The build refuses " \
                        "such a layer.", limits: [
            refused_part(:subtract,
                         "its display cannot take what is behind a layer away from the layer. " \
                         "To fix this, take out `subtract: true`.",
                         because: :hardware,
                         source: "GBATEK, \"LCD I/O Color Special Effects\"")
          ]),
          layer: works("see `layers`."),
          background: works("`first_color_solid: true` is refused: this build does not make it yet. " \
                            "`cells_in_front: true` is refused: an Advance keeps one priority for a whole background, and no priority for one cell. To put a whole background in front of the sprites, use `layers`. " \
                            "`above_row:` is refused: this build does not make it yet. `hide` and `show` switch the " \
                            "layer of the background off and on in the display settings. They use no window, so a " \
                            "game can hide a background and have a light. `show_only_inside` uses the " \
                            "display's second window. One background at a time can be held to a box. A game " \
                            "that holds one cannot also have a light, a status bar, a fade held to part of the " \
                            "screen, or a fade under a layer, because these need the same windows. With " \
                            "`held: true`, the cells a pass changes with `set_tile` wait in work memory and go " \
                            "into video memory together in the gap between frames, so they all show on the next " \
                            "frame. Up to 1024 changes wait. A pass that makes more writes the waiting ones at once. " \
                            "A `background` line that the game loop runs while a painted screen is up shows " \
                            "nothing over that screen. A line that the screen's scene runs shows. So the build " \
                            "warns about the first kind of line.", limits: [
            refused_part(:walking_background_lists,
                         "a background that walks between areas can draw with one list that the game changes. This build does not make more yet.", because: :not_made),
            refused_part(:solid_first_color,
                         "this build does not show a background's first colour at place 0 yet. To fix this, take away `first_color_solid: true`.", because: :not_made),
            refused_part(:cells_in_front,
                         "an Advance keeps one priority for a whole background, and this build does not make single cells in front of the sprites yet.", because: :not_made)
          ]),
          status_bar: works("the bar takes one of the four background layers. A game with a bar cannot also " \
                            "have a light, a fade held to part of the screen, or a fade under a layer, because " \
                            "these need the same part of the display."),

          # --- text ---
          draw_text: works, draw_number: works, text_width: works, text_height: works,
          font: works("a font of the game's own pictures (`pictures:` or `strip:`) draws each character as its " \
                      "picture: a `blit` on a painted screen, a sprite on a tiled one."),
          menu: works,

          # --- numbers and logic ---
          var: works, save_var: works, save_data: works, save_list: works, clock: works, saves_keep_everything: works,
          part: works, start_over: works,
          list: works,
          func: works, call: works, scene: works,
          uses: works("a pack's verbs are verbs of the game's own, and each one has its answer here."),
          data_pack: works("the cartridge holds what each slot holds, as if the game had written it."),
          table_groups: works("the cartridge holds every table in reach the whole time, so `load` reads nothing and costs nothing."),
          shell_screen: works("the cartridge holds nothing of it. Only a build as a shell shows a first screen."),
          dump_func: works("it lists the ARM a routine was made into."),
          entry: works("the game can write raw ARM instructions, the machine code of the Advance's processor."),

          # --- input ---
          held: works("the ten buttons a Game Boy Advance has, the shoulder buttons `:l` and `:r` among them. " \
                      "`:x` and `:y` are refused: it has no X or Y button. " \
                      "`player: 2` or more is refused, and `players:` more than 1 is refused too: it has one controller. " \
                      "`player: :any` reads that one controller."),
          pressed: works("see `held`."),
          pulled: works("0 or 100. Each button of a Game Boy Advance is on or off, so a button reads 100 while it is " \
                        "held and 0 when it is not. It has no `:l2` or `:r2`, and the build refuses them as `held` does."),
          max_players: works,
          drawing_for_local_player: works("the player is always 1: a cartridge is played by one person."),
          mark: works("the mark is one more of the console's sprites, shown over the sprite it marks."),
          players_connected: works("always 1: a Game Boy Advance has one controller."),
          rumble: works("the cartridge carries a rumble motor, and the motor runs on the frames the pattern " \
                        "says. The build marks the cartridge so the emulator it is checked in runs a motor. Other " \
                        "emulators run one only for the few real cartridges they know. A game can read the `clock` " \
                        "and rumble too: the clock and the motor share the cartridge's port."),
          computer_keys: works(Answers::COMPUTER_ONLY), computer_gamepad: works(Answers::COMPUTER_ONLY),

          # --- randomness ---
          seed: works, randomize: works, roll: works, rand: works, chance: works, random_numbers: works,

          # --- sound and music ---
          "sound:": works("#{Answers::MAIN_VOLUME_EIGHTHS} The square, wave and noise voices can also play at " \
                              "a half or a quarter of each step, so a quiet main volume is nearer. Recordings " \
                              "play at half or at all, whichever is nearer."),
          define_sound: works, beep: works, noise: works, wave: works, stop_wave: works,
          song: works("#{Answers::PAN_LEAD} #{Answers::NEAREST_SIDE} #{Answers::RECORDINGS_FROM_BOTH} #{Answers::NO_FM_PARTS}"),
          play_song: works, stop_music: works, hold_music: works, release_music: works,
          music_volume: works, fade_music_in: works, fade_music_out: works,
          sound_driver: works("#{Answers::DRIVER_RATE} " \
                              "The timer (`interrupts_per_second:`) works, with `effects_start: :on_next_tick`, " \
                              "`silent_music_stops_ticks: true` and a request's `sent_after_rows:`. A request with " \
                              "`now: true` works where the driver wakes once a frame at the screen's own rate " \
                              "(`interrupts_per_second: 16_777_216 / 280_896r`, with no `first_wake_at:` and no change of " \
                              "clock): it starts at the call. At another rate it is refused, and so is " \
                              "`effects_at_once:`: this build does not make them yet."),
          sound_driver_clock: refused(Answers::CLOCK_NOT_MADE, because: :not_made),
          songs: works("#{Answers::GLIDES_CARRY_ON} #{Answers::NOTE_VOICES}"),
          sound_effects: works(Answers::NOTE_FADE_MIXED), sample: works, instrument: works,
          chip_song: works("it plays as the recording the log's writes make (see `sample`), since the console has no AdLib card."),
          chip_effect: works("see `chip_song`.")
        })

        # Answers#refusals, and each see-through layer that holds a background and a sprite on one
        # screen (#background_and_sprite_refusals).
        def self.refusals(nodes, console, **)
          nodes = nodes.to_a
          super + background_and_sprite_refusals(nodes.find { |node| node.kind == :program })
        end

        # One Refusal for the first see-through layer of +program+ that holds a background and a
        # sprite on one screen.
        #
        # The display mixes the near side of a blend with the one layer directly behind it at each
        # pixel: two things, never three. The interpreter paints back to front, so a see-through
        # sprite over its own layer's background is mixed with that background already mixed with
        # the floor, three things, and no setting of the blend unit shows that picture. As built,
        # the layer's background is only the near side (Backends::GBA::LayerBlend#blend_control), so
        # the display draws the sprite solid there; naming the background on the far side too would
        # mix the sprite with the background alone and lose the floor. So the build refuses the
        # arrangement, as it refuses two see-through layers on one screen
        # (Guardrails::Checks::SeeThroughPerScreen). A sprite is in the layer where it was declared
        # there, and where the game can put it there as it runs (`put_in_layer`, a `showing:` list
        # included).
        def self.background_and_sprite_refusals(program)
          return [] unless program

          layers = IR::SeeThrough.layers(program)
          IR::Stacking.screenfuls(program).each do |screenful|
            layers.each do |layer|
              next unless screenful.scenery.any? { |node| node.layer == layer.name }
              next unless screenful.objects.any? { |node| node.layer == layer.name || node.layers&.include?(layer.name) }

              return [Answers::Refusal.new(node: layer, words: background_and_sprite_message(layer, screenful.scene),
                                           because: :hardware, verb: :layers, part: nil)]
            end
          end
          []
        end

        def self.background_and_sprite_message(layer, scene)
          screen = scene ? "In the scene :#{IR::Modes.strip_scene_prefix(scene)}, see-through" : "See-through"
          "#{screen} layer :#{layer.name} holds a background and a sprite. A Game Boy Advance mixes a " \
            "see-through sprite with one thing behind it, not two. Over the layer's own background, the " \
            "sprite cannot also show what is behind the layer. To fix this, put the sprite or the background " \
            "in a layer that is not see-through."
        end
        private_class_method :background_and_sprite_refusals, :background_and_sprite_message

        # What .claude/dsl/game-boy-advance.md says: the answers with words of their own, then every
        # other verb by name.
        def self.reference
          said, plain = (ANSWERS.keys - Answers::LEFT_OFF_THE_PAGE).partition do |verb|
            answer(verb).words != PLAIN || answer(verb).shortfalls.any?
          end
          # The plain ones by name, in lines of about a hundred characters.
          names = "#{plain.map { |verb| "`#{verb}`" }.join(', ')}.".gsub(/(.{1,96})(?:\s+|\z)/, "\\1\n").chomp
          <<~MARKDOWN
            # The Game Boy Advance — what every verb does there

            A game built for the Advance (`VBlank.game "NAME", consoles: %i[gba]`, then
            `vblank build`) has a 240×160 screen (`screen_width`, `screen_height`), ten buttons,
            four backgrounds, 128 sprites and lists of sixteen colours. The verbs were written for
            the Advance first, and the Advance lacks the hardware for none of them. A verb that this
            build does not make yet is **refused**. A few verbs have a part that does not work.
            Those answer **partly** — the verb works, but for the parts listed under it. The Game
            Boy Color's answers are in `.claude/dsl/game-boy-color.md`.

            #{answer_lines(said).join("\n")}

            These work as their group files say:

            #{names}
          MARKDOWN
        end
      end
    end
  end
end
