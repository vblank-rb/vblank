# frozen_string_literal: true

module VBlank
  module Console
    module Answers
      # What every verb does on a PLAYSTATION (Console::Answers says what an answer is).
      #
      # The PlayStation is a 32-bit console of 1994 with a MIPS R3000A at its heart and a graphics
      # chip that draws flat, shaded and textured triangles, rectangles and lines into a megabyte of
      # video RAM of its own. It has no tiles and no sprites in the older consoles' sense:
      # everything on the screen is drawn by the graphics chip, every frame, from a list of
      # commands. So a sprite is a textured rectangle, a background is a picture kept in video RAM
      # and drawn as one, and there is no limit of sprites on a row. Its colours are 15 bits, as the
      # Advance's are, through lists of 16 or 256 colours kept in video RAM. It has no clock chip,
      # and its pad has more buttons than the Advance's.
      #
      # A game names which consoles it is for (`VBlank.game "PONG", consoles: %i[gba ps1]`), and is
      # laid out from `screen_width` and `screen_height` rather than from 240 and 160, so the same
      # game fills each screen.
      #
      # An answer here is what the console's hardware does. What the PlayStation build does not make
      # yet is the lowering's own list (Backends::PS1::Lowering::NOT_LOWERED_YET), which the page
      # shows under its own heading and the build refuses by name.
      module PS1
        extend Answers

        PAGE = ".claude/dsl/playstation.md"

        PLAIN = "the same as on the Advance."

        # The amounts a see-through layer can be seen through by. The graphics chip mixes a texel
        # with the pixel under it in a few fixed ways (PS1Hardware::SEMI_TRANSPARENCY_MODES), never
        # by the Advance's sixteenths, so a layer's two shares (IR::SeeThrough.weights) must be one
        # of those, or need no mix (PS1Hardware::SOLID_SHARES, HIDDEN_SHARES). Each amount is a
        # range, as the shares round.
        SEE_THROUGH_AMOUNTS = "A layer of backgrounds can be see-through by three amounts only. They are the " \
                              "amounts the graphics chip can mix. The first is half of the layer over half of what " \
                              "is behind it: `transparency:` from 50 to 56, or `shows: 50, shows_behind: 50`. The " \
                              "second is all of the layer added to all of what is behind it: `shows: 100, " \
                              "shows_behind: 100`. The third is a quarter of the layer added to all of what is " \
                              "behind it: `shows: 25, shows_behind: 100`. A layer can also be solid (`transparency: " \
                              "0`) or not seen at all (`transparency: 100`). The build refuses other amounts. " \
                              "`subtract: true` is refused too. The graphics chip can take a layer away from what " \
                              "is behind it, but it cannot take what is behind away from the layer."

        # The same three for a face of a place (#see_through_face_refusals).
        FACE_SEE_THROUGH_AMOUNTS = "A face can be see-through by three amounts only. They are the amounts the " \
                                   "graphics chip can mix. The first is half of the face over half of what is " \
                                   "behind it: `transparency:` from 50 to 56, or `shows: 50, shows_behind: 50`. " \
                                   "The second is all of the face added to all of what is behind it: `shows: " \
                                   "100, shows_behind: 100`. The third is a quarter of the face added to all of " \
                                   "what is behind it: `shows: 25, shows_behind: 100`. A face can also be solid " \
                                   "(`transparency: 0`) or not seen at all (`transparency: 100`)."

        ANSWERS = Ractor.make_shareable({
          # --- building, the screen and settings ---
          screen: works("`screen :bitmap` and `screen :tiled` work: the graphics chip draws both into video RAM. " \
                        "The game's screen is the PlayStation's whole picture, 320 × 240, so a game laid out from " \
                        "`screen_width` and `screen_height` fills it, and a painted picture has a colour of fifteen " \
                        "bits in each pixel, the same colours as on the Advance. " \
                        "`tear_free: true` keeps two pictures, one drawn while the other shows. The build does not " \
                        "make `screen :rotozoom` yet: it refuses it and says so. `pixel_size: 2` " \
                        "is refused: the build does not show a painted screen bigger yet. `shown_rows:` is " \
                        "refused: a PlayStation can write its video memory at any time, so rows that do not " \
                        "show give it no more time.", limits: [
            refused_part(:bigger_pixels,
                         "this build does not show a painted screen bigger yet. To fix this, " \
                         "take out `pixel_size:`, or give it only to a console that has it " \
                         "(`built_for?`).",
                         because: :not_made),
            refused_part(:given_up_rows,
                         "it can write its video memory at any time, so rows that do not show " \
                         "give it no more time. To fix this, take out `shown_rows:`, or give " \
                         "it only to a Super Nintendo (`built_for?(:snes)`).",
                         because: :hardware,
                         source: "psx-spx, \"Graphics Processing Unit (GPU)\"")
          ]),
          setting: works,
          feature?: works,
          built_for_computer?: works("false on a PlayStation."),
          console: works("it gives this console's own numbers (see `screen.md`)."),
          built_for?: works("true when asked about :ps1."),
          screen_width: works("320 on a PlayStation."),
          screen_height: works("240 on a PlayStation."),
          border: works("it does nothing on a PlayStation, which shows the game's screen whole."),
          wait_vblank: works("in a game loop, the sprites and scroll of a pass show on the frame after the wait. " \
                             "If a game writes the wait in a scene or an `if`, they show a frame later than that."),
          halt: works,
          debug_halt: works("the game stops there, as `halt` does; the program is not cut short."),
          game_loop: works,
          once_a_frame: works,
          hold_frame: works,
          frames_since_power_on: works,
          each_pass: works,
          every: works,
          after: works,
          repeat: works,
          timer: works("a timer ticks by the frame, as the interpreter counts it."),

          # --- drawing on a painted screen ---
          pixel: works,
          fill_rect: works,
          draw_rect_at: works,
          draw_column_at: works("the graphics chip stretches the column, so which row of the picture a screen row " \
                                "shows can be a row apart from the other builds'."),
          place: works("a place is data in the program."),
          viewer: works("a viewer is variables."),
          change_picture: works("every picture the place lists is in video memory from the start, so a change " \
                                "copies nothing."),
          shading: works("a shading is data in the program."),
          sunlight: works("the build works out the colours of each lit side, so a colour of the light costs " \
                          "nothing as the game runs."),
          fog: works("the maths chip mixes each corner's colour toward the fog's, and the graphics chip " \
                     "blends the corners across the face. To make a long floor fade smoothly, " \
                     "make it of shorter faces. A line with fog draws about as fast as a line with " \
                     "`fog: false`. A line that `rom.profile` lists as slower takes much more time with fog.", limits: [
            refused_part(:fog_over_pictures,
                         "this build does not fade a face that shows a picture into fog yet. To fix this, give " \
                         "that `draw_place` line `fog: false`, or give its faces colors.", because: :not_made)
          ]),
          screen_spot: works("the processor turns and projects the point, as the drawing of a place does."),
          draw_place: works("it draws as on the other consoles. The PlayStation's maths chip turns and projects " \
                            "the corners for a line that it can take, and the processor does this for the other " \
                            "lines. `rom.profile` lists the slower lines and tells you why. The graphics chip " \
                            "fills each face, by its own rules. Thus some pixels of a face's picture are one pixel or " \
                            "one picture pixel away from where the other consoles put them. In perspective, the " \
                            "processor cuts a face into rectangles, and the picture is exact at the corners of each " \
                            "rectangle. The rectangles are small where the face is near and at a slant. They are " \
                            "narrow in the direction where the distance changes. Thus the picture of a face is " \
                            "approximately three pixels or less from its exact place, lit or not. With " \
                            "`perspective: :every_pixel` it is approximately two pixels or less. The faces are then " \
                            "cut into more rectangles, and a place seen close takes approximately 30% more of the " \
                            "processor's time. If one `draw_place` line of a place asks for `:every_pixel`, all the " \
                            "lines of that place are cut so. If a face of a `perspective: :none` line meets a face " \
                            "in perspective, single pixels of the background can show along their edge. On a line " \
                            "that `rom.profile` lists as slower, the picture can be approximately four pixels from " \
                            "its exact place (two pixels for `:every_pixel`). In perspective, such a line can " \
                            "also show single pixels of the background along an edge that two faces share. A " \
                            "picture of 64 pixels or less each way does not show its first row or column past the " \
                            "far edges of a face, if no face repeats it and `change_picture` changes no picture of " \
                            "its place. Other pictures can show dots there. So can the pictures of a place whose " \
                            "faces come from a data pack, and of a game with too little memory to keep a " \
                            "copy of their edges. The picture of a near wall stays on " \
                            "the wall as the view turns. A face that is far " \
                            "away or seen straight on is cut into few rectangles or none. The graphics chip lights a " \
                            "face, as the console's own games did: it makes each picture pixel darker by the light, " \
                            "which changes smoothly across the face. Where the light on a small part of a face " \
                            "changes by less than the screen can show, that part is drawn in one shade, which is " \
                            "faster. If the shading makes each colour darker evenly, " \
                            "a pixel is mostly one level or less from the shading's colour. If the shading changes " \
                            "colours in another way, the pixel is the picture's colour made darker. With " \
                            "`perspective: :none`, the light of a large face that leans can be many levels off. Cut " \
                            "such a face into faces of 64 pixels or less on screen. The graphics chip mixes a " \
                            "see-through face (`transparency:`, `shows:`) with what is drawn under it, by " \
                            "three amounts only: `transparency: 50`, `shows: 100, shows_behind: 100` and " \
                            "`shows: 25, shows_behind: 100`. The build refuses other amounts."),
          clear_screen: works,
          inside: works,
          grid: works,
          camera: works("on a screen drawn from tiles, the camera moves every background and every sprite. A painted " \
                        "(bitmap) screen is the size of the screen, so moving the view over it shows black past the " \
                        "picture's edge. Sprites over the picture (`over_picture: true`) stay where they are."),
          redraw_on_change: works,

          # --- fades, tints and screen effects ---
          fade: works("`fade` and `tint` change the colours the console shows. On a screen drawn from tiles every " \
                      "list of colours the graphics chip reads is worked out again, once, on a pass that changes them. " \
                      "A painted screen that fades is drawn with a number for each colour, 256 colours at most. At the " \
                      "end of each pass, the graphics chip copies it onto the screen through a list of those colours. " \
                      "When the fade changes, the game changes that list. How the chip fades part of the screen (`inside:`, " \
                      "`outside:`, `under:`) is decided when that is made: until then the build refuses it and says so. " \
                      "`fade ..., by:` and `back_by:` move each of red, green and " \
                      "blue by the same number of its 31, in the same lists of colours.", limits: [
            refused_part(:part_of_screen,
                         "this build does not fade part of the screen yet. To fix this, fade " \
                         "the whole screen: take out `under:`, `inside:` and `outside:`.",
                         because: :not_made)
          ]),
          tint: works,
          fade_in: works,
          fade_out: works,
          flash_screen: works,
          fade_level: works,
          shake_screen: works("see `camera`."),
          pixelate: works("on a painted screen, the picture stays as the game painted it. As the screen is shown, the " \
                          "graphics chip copies it in blocks, because the chip has no mosaic. Sprites over the picture " \
                          "(`over_picture: true`) are not in blocks. On a screen drawn from tiles, this build does not " \
                          "make `pixelate` yet, and refuses it."),
          pixelate_in: works("see `pixelate`."),
          pixelate_out: works("see `pixelate`."),
          pixelate_size: works,
          spotlight: refused("this build does not make a light yet. To fix this, use `fade` to " \
                             "darken the whole screen, or leave `:ps1` out of `consoles:`.", because: :not_made),
          iris_in: refused("the iris is the game's light closing, and this build does not make a light yet. " \
                           "Use `fade_out` and `fade_in`.", because: :not_made),
          iris_out: refused("see `iris_in`.", because: :not_made),
          iris_shut?: refused("see `iris_in`.", because: :not_made),
          pulse: refused("this build does not make a sprite that turns or resizes yet. To fix " \
                         "this, draw the sprite's sizes as poses and `face` them in turn.", because: :not_made),
          camera_follows: works("see `camera`."),

          # --- pictures and sprites ---
          image: works("a picture is kept in video RAM. A picture of 16 colours or fewer takes 4 bits a " \
                     "pixel, and one of 256 or fewer takes 8, each pixel a number into a list of its " \
                     "colours. Pictures share a list where their colours fit in one. A picture of more " \
                     "colours takes 16 bits a pixel. A game whose pictures do not fit in video RAM " \
                     "beside the screen is refused when it is built.", limits: [
            refused_part(:painted_array,
                         "this build does not make a game that paints a picture from a list yet.", because: :not_made),
            refused_part(:pose_banks,
                         "this build does not make a pose whose pieces are drawn from several banks of colors yet.", because: :not_made)
          ]),
          color: works("a colour has fifteen bits, as on the Advance."),
          rgb: works("see `color`."),
          rgb8: works("see `color`."),
          colors: works("a list of colours holds 256 places on a PlayStation, the first see-through."),
          recolor: works("on a screen drawn from tiles, the list's colours are written into the lists of " \
                       "colours the graphics chip reads, so everything drawn with it changes on the same " \
                       "pass. On a painted screen, a list changes the sprites that draw with it. The " \
                       "build makes sprites over a painted screen (`over_picture: true`) drawn with " \
                       "another list.", limits: [
            refused_part(:painted_changing_list,
                         "this build does not make a game that changes a list of colours on a painted screen yet.", because: :not_made)
          ]),
          color_walk: works,
          colors_in_use: works,
          colors_name_of: works,
          mirror: works,
          upside_down: works,
          blit: works,
          sprite: works("a sprite is a picture the graphics chip draws each frame, any size up to 256 × " \
                      "256. There is no limit of sprites on a row of the screen. A sprite whose poses " \
                      "are drawn from different lists of colors shows each pose in the colors of its " \
                      "own list. It can follow those lists (`draw_with({ hero: :hero })`), or draw them " \
                      "all with one other list (`draw_with({ hero: :white, cape: :white })`). On a " \
                      "painted screen, a sprite with `over_picture: true` is drawn over a copy of the " \
                      "picture as it goes to the screen, so the picture stays as the game painted it. A " \
                      "sprite without it is painted into the picture, and what it covers is put back as " \
                      "it moves.", limits: [
            refused_part(:turning,
                         "this build does not make a sprite that turns or resizes yet. To fix this, draw the turns as poses.", because: :not_made)
          ]),
          draw_in_order: works,
          hide_sprites: works,
          picture_groups: refused("this build does not make groups of pictures yet. To fix this, build the game for the " \
                        "Game Boy Advance alone for now (`consoles: %i[gba]`).", because: :not_made),
          pool: works,
          box: works,

          # --- backgrounds and layers ---
          tiles: works(limits: [
            refused_part(:painted_array,
                         "this build does not make a game that paints a picture from a list yet. To fix this, make " \
                         "each picture with `image`.", because: :not_made)
          ]),
          background: works("with `first_color_solid: true`, a tile's place 0 shows the first colour of its list, as on the Game Boy Color. " \
                            "A sprite behind such a background is refused: this build does not make it yet, nor `cells_in_front: true` " \
                            "on it where a sprite is in the game or another background is in front. " \
                            "a background is a picture kept in video RAM, drawn by the graphics chip at its scroll. " \
                            "Each pixel is a number into a list of the background's colours, 4 bits a pixel for 15 " \
                            "colours or fewer and 8 for 255 or fewer, so `draw_with` and a fade change one list. " \
                            "A background of more colours takes 16 bits a pixel, and its colours cannot change. " \
                            "With `cells_in_front: true`, each cell that the map marks is in front of every sprite: " \
                            "the graphics chip draws those cells again after the sprites. A sprite told `in_front: true` is drawn again after them, so it is in front of those cells too. " \
                            "A map can be bigger than 64 tiles across or down, up to 8192 each way, or a background can " \
                            "have maps of different sizes. The map stays in the program, and the tiles are copied into " \
                            "video memory as they come into view. A map that `set_tile` changes is also kept in memory, " \
                            "2 bytes a tile: a map of 300 by 200 tiles takes about 117K. " \
                            "If the tiles of all the backgrounds do not fit in video memory together, each scene's " \
                            "own tiles are copied in as that scene starts. " \
                            "The build does not make these yet: `held: true`, `hide`, `show`, " \
                            "`show_only_inside`, `scroll_each_row`, `above_row:`, tiles of 16 by 16, and a background " \
                            "that turns or resizes. It refuses each of them and says so. On a painted screen, a background is painted into the " \
                            "picture where it is put up. The build does not make one there that moves or changes yet. A " \
                            "game can show a painted screen and one drawn from tiles at different times; the build does " \
                            "not make a fade or a tint in such a game yet. It refuses each of these and says so.", limits: [
            refused_part(:solid_first_color_behind_sprite,
                         "this build does not draw a sprite behind a background that shows its first colour yet.", because: :not_made),
            refused_part(:solid_first_color_in_front,
                         "this build does not draw a background with both `first_color_solid: true` and `cells_in_front: true` yet, " \
                         "where a sprite is in the game or another background is in front of it.", because: :not_made),
            refused_part(:turning_background,
                         "this build does not turn or resize a background yet. To fix this, take away " \
                         "`rotate!` and `scale`, or draw each size or turn as a picture of its own.",
                         because: :not_made),
            refused_part(:solid_first_color_turning_tiles,
                         "this build does not make tiles that take turns yet. A game that paints a picture from a list is refused.",
                         because: :not_made)
          ]),
          status_bar: works,
          canvas: refused("a canvas paints a picture from a list, and this build does not make that yet. " \
                          "To fix this, draw the picture with sprites and backgrounds, or leave " \
                          "`:ps1` out of `consoles:`.", because: :not_made),
          tile_pictures: refused("a tile that takes turns paints a picture from a list, and this build does not " \
                                 "make that yet. To fix this, draw each picture with `image`, or leave " \
                                 "`:ps1` out of `consoles:`.", because: :not_made),
          sprite_tiles: refused("this build does not make it yet. The console can draw poses from tiles the game loads. " \
                                "To fix this, build the game for the Game Boy Advance alone for now (`consoles: %i[gba]`).",
                                because: :not_made),
          layers: works("a layer holds a background or sprites. #{SEE_THROUGH_AMOUNTS} An amount the game works " \
                        "out as it runs is refused too. A see-through layer of sprites is refused: this build does " \
                        "not make it yet.", limits: [
            refused_part(:subtract,
                         "its graphics chip cannot take what is behind away from the layer. To " \
                         "fix this, take out `subtract: true`.",
                         because: :hardware,
                         source: "psx-spx, \"Graphics Processing Unit (GPU)\", \"Semi-transparency\"")
          ]),
          layer: works("see `layers`."),

          # --- text ---
          draw_text: works,
          draw_number: works("see `draw_text`."),
          font: works("a font of the game's own pictures (`pictures:` or `strip:`) draws each character as its " \
                      "picture: a `blit` on a painted screen, a sprite on a tiled one."),
          text_width: works,
          text_height: works,
          menu: works,

          # --- numbers and logic ---
          var: works("a variable is the same 32-bit whole number as on the Advance."),
          save_var: refused("this build does not keep a save on the memory card yet. To fix this, " \
                            "take the saves out of the game, or leave `:ps1` out of `consoles:`.", because: :not_made),
          save_data: refused("see `save_var`.", because: :not_made),
          save_list: refused("see `save_var`.", because: :not_made),
          part: works, start_over: works,
          clock: refused("this build does not read a clock on a PlayStation yet. Ask the player for the time " \
                         "on a screen of the game's own, if the game needs it.", because: :not_made),
          saves_keep_everything: refused("see `save_var`.", because: :not_made),
          list: works,
          func: works("`fast:` means nothing on a PlayStation, which runs all of its code alike."),
          call: works,
          scene: works("see `func` for `fast:`."),
          uses: works("a pack's verbs are verbs of the game's own, and each one has its answer here."),
          data_pack: works("the program holds what each slot holds, as if the game had written it."),
          table_groups: works("the build makes a disc with each group on it: an image of its sectors (.bin) and the " \
                              "cue sheet an emulator opens (.cue). Each set of groups has a room in memory as big as " \
                              "its biggest group. `load` reads the group from the disc into the room at the drive's " \
                              "double speed, about 300K a second. The game waits until the group is in, and the music " \
                              "plays on. If the group is in the room already, `load` reads nothing."),
          shell_screen: works("the program holds nothing of it. Only a build as a shell shows a first screen."),
          dump_func: refused("this build does not list a routine's code for a PlayStation yet.", because: :not_made),
          entry: refused("`entry` is raw ARM for the Advance's processor, which a PlayStation does not have.",
                         because: :hardware, source: "psx-spx, \"CPU Specifications\""),

          # --- input ---
          held: works("a game names the pad's buttons by the shared names: `:a` is Cross, `:b` Circle, `:x` Triangle, " \
                      "`:y` Square, `:l` L1 and `:r` R1, `:l2` L2 and `:r2` R2, with `:select`, `:start` and the D-pad. " \
                      "The pad's own names work too: `:cross`, `:circle`, `:triangle`, `:square`, `:l1` and `:r1`. " \
                      "`player: 2` reads the pad in the second port. `player: 3` and `player: 4` read the pads in a " \
                      "Sony Multitap in the second port, and player 2 is then the pad in its first plug. " \
                      "`player: :any` reads all of them. The build refuses `player: 5` or more, and `players:` " \
                      "more than 4, because it reads four pads. If no Multitap is connected, players 3 and 4 hold " \
                      "no buttons. The console reads the pads while the screen is blank, and a pass uses the " \
                      "reading from the blank before. So a press gets to the game one frame after the pad " \
                      "sees it, as in the console's own games."),
          pressed: works("see `held`."),
          pulled: works("0 or 100. The build reads a digital pad, and each of its buttons is on or off, L2 and R2 " \
                        "too (psx-spx, Controllers). So a button reads 100 while it is held and 0 when it is not."),
          max_players: works,
          drawing_for_local_player: works("the player is always 1: a console is played by one person."),
          mark: works,
          players_connected: works("1 at the start. A player is connected from the first frame that one of their " \
                                   "buttons is down. Then the player stays connected. Players 3 and 4 can connect " \
                                   "only through a Multitap in the second port. If no Multitap is connected, the " \
                                   "count is 1 or 2."),
          rumble: works("nothing is felt. The build reads a digital pad, which has no motor, so the game plays the " \
                        "same without it."),
          computer_keys: works(Answers::COMPUTER_ONLY), computer_gamepad: works(Answers::COMPUTER_ONLY),

          # --- randomness ---
          seed: works, randomize: works, roll: works, rand: works, chance: works, random_numbers: works,

          # --- sound and music ---
          "sound:": works(Answers::MAIN_VOLUME_SETS_CHIP),
          define_sound: works("the sound chip plays a square as a short recording of one wave, on a voice of its own. " \
                              "A fade moves the voice's loudness a step at a time, at the same pace as on the Advance."),
          beep: works("see `define_sound`."),
          noise: works("the sound chip plays the Advance's noise as a recording, at the pitch the game names. " \
                       "A metallic noise is a recording of the Advance's rattle."),
          wave: works("the waveform is played as a short recording of seven waves. Its loudness is one of the same " \
                      "five steps as on the Advance."),
          stop_wave: works,
          song: works("#{Answers::PAN_LEAD} #{Answers::NEAREST_SIDE} #{Answers::RECORDINGS_WHERE_PANNED} #{Answers::NO_FM_PARTS}"),
          play_song: works,
          stop_music: works,
          hold_music: works,
          release_music: works,
          music_volume: works,
          fade_music_in: works,
          fade_music_out: works,
          sound_driver: works("#{Answers::DRIVER_RATE} " \
                              "The timer (`interrupts_per_second:`) works, with `effects_start: :on_next_tick`, " \
                              "`silent_music_stops_ticks: true`, `effects_at_once:`, a request's `sent_after_rows:`, and " \
                              "`now: true` on a song or a sound effect, which the first wake after the call takes up."),
          sound_driver_clock: refused(Answers::CLOCK_NOT_MADE, because: :not_made),
          songs: works("see `song`. #{Answers::GLIDES_CARRY_ON} #{Answers::NOTE_VOICES_NOT_UNDER_VOLUME}"),
          sound_effects: works("see `song`. #{Answers::NOTE_FADE_MIXED}"),
          sample: works("the sound chip plays recordings itself, each on a voice of its own with its own loudness and " \
                        "shape, 16 at once."),
          instrument: works("see `sample`."),
          chip_song: works("it plays as the recording the log's writes make (see `sample`), since the console has no AdLib card."),
          chip_effect: works("see `chip_song`.")
        })

        # The verbs whose refused part is the build's limit and not the console's: a fade of part of
        # the screen asks a console that blends (Console::Questions), and how the PlayStation's
        # graphics chip does it is decided when it is made. Until then the lowering refuses it as
        # not made yet (Backends::PS1::Lowering::NOT_LOWERED_YET), never in the words of hardware
        # the console lacks.
        UNMADE_VERBS = %i[fade].freeze

        # Answers#refusals, less the lines whose verb is one of UNMADE_VERBS, and with each
        # see-through layer whose amounts the graphics chip cannot mix (#see_through_refusals). Each
        # background is drawn by its own layer's way whichever screen is up
        # (Backends::PS1::Lowering::Picture#plane_mix_word).
        def self.refusals(nodes, console, **)
          nodes = nodes.to_a
          super.reject do |refusal|
            question = Questions.question_for(refusal.node, console)
            UNMADE_VERBS.include?(question&.verb)
          end + see_through_refusals(see_through_layers(nodes)) + see_through_face_refusals(nodes)
        end

        # Every see-through layer the layers' declaration in +nodes+ names.
        def self.see_through_layers(nodes) = nodes.select { |node| node.kind == :layers }.flat_map(&:see_through)

        # A see-through layer at an amount the chip does not mix, one Refusal each of +layers+.
        # Console::Questions lets a layer through on a console that mixes by halves and leaves the
        # amounts to the console, since which it mixes is the console's own.
        #
        # A layer that subtracts is not one of them: Console::Questions refuses it, since the chip
        # subtracts the other way round (PS1Hardware::SEMI_TRANSPARENCY_MODES, psx-spx: mode 2 is
        # what is behind less the layer).
        def self.see_through_refusal(layer, words)
          Answers::Refusal.new(node: layer, words: words, because: :hardware, verb: :layers, part: nil)
        end

        def self.see_through_refusals(layers)
          layers.reject(&:subtract).filter_map do |layer|
            unless IR::SeeThrough.fixed?(layer)
              next see_through_refusal(layer, "This game works out how see-through layer :#{layer.name} is as the " \
                                              "game runs. A PlayStation cannot mix a layer by every amount. " \
                                              "#{SEE_THROUGH_AMOUNTS} To fix this, give the layer one of those " \
                                              "amounts as a number for the PlayStation.")
            end
            next if mixes?(IR::SeeThrough.fixed_weights(layer))

            see_through_refusal(layer, "Layer :#{layer.name} is see-through by #{amounts_as_written(layer)}, and a " \
                                       "PlayStation cannot mix that amount. #{SEE_THROUGH_AMOUNTS} To fix this, use " \
                                       "one of those amounts for the PlayStation, for example " \
                                       "`transparency: console.mixes_by_half ? 50 : 40`.")
          end
        end

        # A face see-through by an amount the chip does not mix, one Refusal for each line that
        # makes one. A face's picture holds its amounts and the lines that asked for them
        # (Nodes::Bitmap's shares and see_through_lines).
        def self.see_through_face_refusals(nodes)
          pictures = nodes.select { |node| node.kind == :bitmap && node.shares && !mixes?(node.shares) }
          lines = pictures.flat_map { |picture| picture.see_through_lines.to_a.map { |line| [line, picture] } }
          lines.uniq(&:first).map do |line, picture|
            words = "This face of a place is see-through by an amount that a PlayStation cannot mix. " \
                    "#{FACE_SEE_THROUGH_AMOUNTS} To fix this, give the face one of those amounts."
            Answers::Refusal.new(node: picture.dup.tap { |at_line| at_line.source = line }, words: words,
                                 because: :hardware, verb: :draw_place, part: :see_through_faces)
          end
        end

        # Whether the chip draws a layer or a face at +shares+ (sixteenths of it and of what is
        # behind it).
        def self.mixes?(shares)
          [PS1Hardware::SOLID_SHARES, PS1Hardware::HIDDEN_SHARES].include?(shares) ||
            PS1Hardware::SEMI_TRANSPARENCY_MODES.key?(shares)
        end

        # +layer+'s amounts as the game wrote them, as the words of a refusal show them.
        def self.amounts_as_written(layer)
          return "`transparency: #{layer.behind.value}`" if layer.split

          "`shows: #{layer.shows.value}, shows_behind: #{layer.behind.value}`"
        end

        # What .claude/dsl/playstation.md says: how a PlayStation game looks and what a scene
        # affords (ps1_style.rb), then every answer, in the order ANSWERS gives them, and what the
        # PlayStation's build does not make yet. +not_yet+ is the lowering's own list of the
        # program's kinds it refuses for now, by what they are part of (Kit#answers_page).
        def self.reference(not_yet: {})
          <<~MARKDOWN
            # The PlayStation — what every verb does there

            A game built for the PlayStation too (`VBlank.game "NAME", consoles: %i[gba ps1]`, then
            `vblank build`, which makes a program for each console, or `--console ps1` for the
            PlayStation's alone) is the same game on another machine: a 320×240 screen (`screen_width`,
            `screen_height`), pictures drawn by its graphics chip, colours of fifteen bits and lists of
            256. The build makes a PS-X EXE, the file an emulator or a loader on a real console runs.

            #{LOOK}
            #{budget_words}
            ## What every verb does

            Every verb has one of three answers on a PlayStation:

            - **works** — the same game, played the same way.
            - **partly** — the verb works, but for the parts listed under it.
            - **refused** — the build stops before anything is made, naming the hardware the PlayStation
              lacks or the part this build does not make yet, and what to use instead.

            The Advance's answers are in `.claude/dsl/game-boy-advance.md`.

            #{answer_lines.join("\n")}

            ## Sound with nothing written

            A game with songs or sound effects that writes no `sound_driver` plays on the PlayStation's sound
            timer, woken once a frame (59.83 a second), so the music keeps time however long the game's passes
            are. A game that only beeps starts no timer.

            With `now: true` a request is heard at the next wake, which can be up to a frame after the
            call. A faster `sound_driver interrupts_per_second:` hears it sooner, and steps each wobble, swell
            and shape that much faster.

            ## Not made yet

            #{not_yet_words(not_yet)}
          MARKDOWN
        end

        # The verbs whose steps the build does not make yet, by the part of the build they wait on —
        # the parts of Backends::PS1::Lowering::NOT_LOWERED_YET, and the other parts it refuses by
        # name (Lowering#refuse_unmade_parts!). A verb is here when a game that uses it reaches a
        # step of the part; test_ps1_kind_coverage.rb holds the parts to the lowering's.
        VERBS_NOT_MADE_YET = Ractor.make_shareable({
          "fades, lights and screen effects" => %i[spotlight iris_in iris_out iris_shut?],
          "sprites and tiled backgrounds" => [:canvas, :tile_pictures, :pulse, %i[tiles painted_array]],
          "save memory" => %i[save_var save_data save_list saves_keep_everything],
          "a sound driver clock that changes" => %i[sound_driver_clock]
        })

        # What the page says of the steps the PlayStation's build does not make yet: for each part,
        # the verbs that wait on it and the steps it names in a refusal.
        def self.not_yet_words(not_yet)
          return "The build for the PlayStation makes every kind of step that the answers above do not refuse." if
            not_yet.empty?

          "An answer above is what the PlayStation does with a verb. The build for it is still growing,\n" \
            "and a game that reaches one of these steps is refused, naming the step, until it is made.\n\n" +
            not_yet.map do |part, kinds|
              verbs = VERBS_NOT_MADE_YET.fetch(part, []).map { |entry| "`#{Array(entry).first}`" }.join(", ")
              "- #{part}: the verbs #{verbs}; the steps #{kinds.map { |kind| "`#{kind}`" }.join(', ')}"
            end.join("\n")
        end
      end
    end
  end
end
