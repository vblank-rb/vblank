# frozen_string_literal: true

module VBlank
  module Console
    module Answers
      # What every verb does on a Sega Genesis (Console::Answers says what an answer is).
      #
      # The Genesis is a 16-bit console of 1988 with a 68000 at its heart. Next to the Super
      # Nintendo it has a wider screen (320×224), fewer colours (512 to choose from, 61 on the
      # screen at once: four lists of sixteen that sprites and backgrounds share, each with one
      # place see-through, and the backdrop) and fewer sprites (80 pieces of up to 32×32, 20 on a
      # row). What it lacks is the Advance's painted screen (every picture is tiles), a sprite that
      # turns or resizes, any layer that turns, blending of one layer into another, and the Super
      # Nintendo's colour maths. It has two layers of tiles that scroll, a third (the window) that
      # covers whole rows of tiles, and a sound chip of two kinds: square voices and a noise voice
      # (the PSG), and six voices of frequency-modulated sound (the YM2612).
      #
      # A game names which consoles it is for (`VBlank.game "PONG", consoles: %i[gba genesis]`), and
      # is laid out from `screen_width` and `screen_height` rather than from 240 and 160, so the
      # same game fills each screen.
      #
      # An answer here is what the console's hardware does. What the Genesis build does not make yet
      # is the lowering's own list (Backends::Genesis::Lowering::NOT_LOWERED_YET), which the page
      # shows under its own heading and the build refuses by name.
      module Genesis
        extend Answers

        PAGE = ".claude/dsl/sega-genesis.md"

        PLAIN = "the same as on the Advance."

        # Why a recording plays at full loudness on the Genesis. The cycles are counted from the
        # sound processor's sample loop (Backends::Genesis::Runtime::Recordings#driver) in the Z80's
        # own timings, the common path a sample takes, against its clock over the samples a second
        # it sounds; the look-up is an estimate of two instructions, not code that exists.
        RECORDING_LOUDNESS = "A recording plays at full loudness, whatever its volume: the DAC has no volume of " \
                             "its own. To play it more quietly, the sound processor must scale each sample, about " \
                             "13300 times a second, through a table for each volume. This build does not do that " \
                             "yet. Its sample loop takes about 192 of the 269 cycles it has for each sample, and " \
                             "copies the recording ahead in the rest, so the look-up fits, and 16 tables take 4 KB " \
                             "of its 8 KB of memory. Until then, the music " \
                             "volume and a sound's volume are only in the sound log."

        ANSWERS = Ractor.make_shareable({
          # --- building, the screen and settings ---
          screen: works("`screen :tiled` and `screen :bitmap` work. A Genesis has no painted screen, so a " \
                        "painted (bitmap) screen is made of tiles internally, which holds fifteen colours " \
                        "and black: a game that paints more is refused. `tear_free: true` changes nothing: " \
                        "there is one picture, and what changed in it is copied to the console between " \
                        "frames. A change to most of the screen takes several of those copies, and shows " \
                        "from the top down (see `redraw_on_change`). " \
                        "A backdrop that follows a list of colours (`backdrop:` names a list) works: where " \
                        "the backdrop is a colour the list keeps in its own list of sixteen, the console " \
                        "shows it from there, and otherwise its colour is copied in with the list's. " \
                        "`screen :rotozoom` is refused: a Genesis cannot turn a background. " \
                        "`pixel_size: 2` is refused: a Genesis cannot show a pixel bigger. " \
                        "`shown_rows:` is refused: the build does not give up rows of the screen yet.", limits: [
            refused_part(:turning_screen,
                         "it cannot turn a background. To fix this, use `screen :tiled`.",
                         because: :hardware,
                         source: "plutiedev, \"VDP register reference\""),
            refused_part(:bigger_pixels,
                         "it has no way to show a pixel bigger. To fix this, take out " \
                         "`pixel_size:`, or give it only to a console that has it " \
                         "(`built_for?`).",
                         because: :hardware,
                         source: "plutiedev, \"VDP register reference\""),
            refused_part(:given_up_rows,
                         "this build does not give up rows of the screen yet. To fix this, " \
                         "take out `shown_rows:`, or give it only to a Super Nintendo " \
                         "(`built_for?(:snes)`).",
                         because: :not_made)
          ]),
          setting: works,
          feature?: works,
          built_for_computer?: works("false on a cartridge."),
          console: works("it gives this console's own numbers (see `screen.md`)."),
          built_for?: works("true when asked about :genesis."),
          screen_width: works("320 on a Genesis."),
          screen_height: works("224 on a Genesis."),
          border: works("it does nothing on a Genesis, which shows the game's screen whole."),
          wait_vblank: works("in a game loop, the sprites and scroll of a pass show on the frame after the wait. " \
                             "If a game writes the wait in a scene or an `if`, they show a frame later than that."),
          halt: works,
          debug_halt: works("the game stops there, as `halt` does; the cartridge is not cut short."),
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
          draw_column_at: works,
          place: works("a place is data in the cartridge. To draw it is refused: see `draw_place`."),
          viewer: works("a viewer is variables. To draw a place from it is refused: see `draw_place`."),
          change_picture: works("a slot is a number in a list. To draw the place is refused: see `draw_place`."),
          shading: works("a shading is data in the cartridge. To draw a place with it is refused: see `draw_place`."),
          sunlight: works("the light of a place is data in the cartridge. To draw the place is refused: see `draw_place`."),
          fog: works("the fog of a place is data in the cartridge. To draw the place is refused: see `draw_place`."),
          screen_spot: works("the processor turns and projects the point."),
          draw_place: refused("this build does not draw a place on a Genesis yet.", because: :not_made),
          clear_screen: works,
          inside: works,
          grid: works,
          camera: works("a painted screen is the size of the screen, so moving the view over it shows " \
                        "the backdrop past the picture's edge. The view can move 192 pixels across and 32 " \
                        "down, either way. If a game moves it further, the game stops and says so. To move " \
                        "over a bigger world, use a tiled background and `scroll_to`. On a tiled screen the " \
                        "camera moves the backgrounds and the sprites together, with no such limit."),
          redraw_on_change: works("a painted screen is copied to the console in the blank between frames, and " \
                                  "only the squares that changed. A blank holds about a tenth of the screen, so " \
                                  "a pass that changes all of it takes about eleven frames to show."),

          # --- fades, tints and screen effects ---
          fade: works("`fade` and `tint` change the colours the console shows, not the picture: the colour " \
                      "memory is written again for each step, since a Genesis has no brightness control. " \
                      "`inside:`, `outside:` and `under:` are refused: the build cannot fade part of the " \
                      "screen on a Genesis.",
                      page_note: "`fade ..., by:` and `back_by:` move each of red, green " \
                                 "and blue by the same number of its 31, and the console shows " \
                                 "the answer in its 8 levels.", limits: [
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
          shake_screen: works,
          pixelate: refused("this build does not show the screen in blocks on a Genesis yet. Use `fade_out` " \
                            "and `fade_in` to go from one screen to the next.", because: :not_made),
          pixelate_in: refused("see `pixelate`.", because: :not_made),
          pixelate_out: refused("see `pixelate`.", because: :not_made),
          pixelate_size: works,
          spotlight: refused("this build does not darken the screen outside a light yet. Use " \
                             "`fade` to darken the whole screen.", because: :not_made),
          iris_in: refused("the iris is the game's light closing, and this build does not make a light yet. " \
                           "Use `fade_out` and `fade_in`.", because: :not_made),
          iris_out: refused("see `iris_in`.", because: :not_made),
          iris_shut?: refused("see `iris_in`.", because: :not_made),
          pulse: refused("a Genesis cannot resize a sprite. Draw the sprite's sizes as poses and `face` them in turn.",
                         because: :hardware, source: "plutiedev, \"Scaling sprites\""),
          camera_follows: works,

          # --- pictures and sprites ---
          image: works("a sprite's picture and a background's tile hold fifteen colours and see-through, " \
                     "from lists of sixteen. The four lists are shared by the sprites and the " \
                     "backgrounds.", limits: [
            refused_part(:many_colors,
                         "a sprite's picture shows 15 colours and see-through.", because: :hardware,
                         source: "plutiedev, \"Tiles and palettes\""),
            refused_part(:many_colors_background,
                         "a background tile shows 15 colours and see-through.", because: :hardware,
                         source: "plutiedev, \"Tiles and palettes\""),
            refused_part(:painted_array,
                         "this build does not make a picture that is painted from a list yet.", because: :not_made)
          ]),
          color: works("a colour has nine bits on a Genesis: three each of red, green and blue. A game names " \
                       "a colour in fifteen bits, and the Genesis shows the top three bits of each channel, " \
                       "as the interpreter does for the Genesis."),
          rgb: works("see `color`."),
          rgb8: works("see `color`."),
          colors: works("a list of colours holds sixteen places on a Genesis, the first see-through. The console " \
                        "holds four lists on each screen, for the sprites and the backgrounds together. A list that " \
                        "the game does not change takes one of the four, however many things draw with it: the " \
                        "sprites and a background told `draw_with` that list use the same one. If the pictures of " \
                        "all the scenes need more than four lists, each scene gets the lists that every scene does " \
                        "not use, and writes its own colours into them when it starts. A list that the game changes " \
                        "keeps the same one of the four in every scene that draws with it. If the scenes still need " \
                        "more, a scene that does not draw with that list uses its one for its own colours. If the " \
                        "scenes still need more, each picture declared with a list of 15 colours or fewer is drawn " \
                        "from one list that holds that list's colours in order, as a Genesis game's pieces each name " \
                        "a palette line. If a " \
                        "scene does not fit, the build stops and says what each kept list holds."),
          recolor: works("a list told to hold other colours keeps one of the four lists to itself for the whole " \
                         "game, written over in the blank. In a game whose scenes need more than four lists, it keeps " \
                         "that one only in the scenes that draw with it (see `colors`). The sprites and the backgrounds drawn with it are drawn " \
                         "from that one list, however many sets it holds in turn. A background with tiles from other " \
                         "lists too draws only its tiles of that list from it, since each cell names its own list. " \
                         "A background that draws with several lists the game changes draws its tiles of each " \
                         "list from that list, so every list of a screen can change on one frame. " \
                         "If a background draws with more lists than the four, its short lists share one of the four. " \
                         "A list of three colours uses three of the fifteen places, so five such lists fit in one. " \
                         "A sprite's list does not share. " \
                         "A sprite whose pictures are drawn " \
                         "in the list's colours, and drawn with that list alone, keeps no list for its own colours. " \
                         "A sprite drawn with several lists " \
                         "(`draw_with [...], showing:`) takes one of the four for each list. " \
                         "If those lists do not fit, and the game does not change them, the build makes a copy of the " \
                         "sprite's pictures for each list instead. The copies use the video memory of more pictures, " \
                         "and they use one of the four together when all their colours fit in fifteen."),
          color_walk: works,
          colors_in_use: works,
          colors_name_of: works,
          mirror: works,
          upside_down: works,
          blit: works,
          sprite: works("a sprite is made of the console's pieces. A piece is up to 32×32 pixels, so a " \
                      "picture of 32×32 or smaller is one piece, and the build covers a bigger picture " \
                      "with few pieces. A sprite whose poses are drawn from different lists of colors " \
                      "shows each pose in the colors of its own list, and it can follow those lists " \
                      "(`draw_with({ hero: :hero })`). It can also draw all those lists with one other " \
                      "list (`draw_with({ hero: :white, cape: :white })`). Each list that it follows " \
                      "uses one of the four palettes. Sprites that show the same poses use one table of " \
                      "them. The build draws a pose read from the frames of a data pack as the pieces " \
                      "of its frame. Each piece of the frame is one piece of the console. The video " \
                      "memory keeps each 8×8 square of picture one time. Every sprite and background " \
                      "that shows the square uses it, mirrored or upside down too. So a screen drawn " \
                      "from one slot of tiles uses each tile of the slot one time. If the pictures of a " \
                      "screen need more squares than the video memory holds, a sprite whose pose " \
                      "changes keeps room for one pose, as on the Advance. When the sprite changes " \
                      "pose, the console copies that pose in from the cartridge between two frames. " \
                      "Poses from the frames of a data pack work the same way. If the pictures do not " \
                      "fit even so, the build stops. It says how many squares they need and which " \
                      "pictures use the most. The Genesis shows 80 pieces at once, and 20 pieces and " \
                      "320 pixels of sprites on any one row of the screen. A piece spends its whole " \
                      "width of those 320 pixels, its clear pixels and the pixels off the screen too. " \
                      "If there are more, some are not shown: past 20 pieces on a row, the pieces " \
                      "furthest back; past 320 pixels, the rest of the pieces furthest back; past 80 " \
                      "pieces, the pieces in front, on the whole screen. No error shows as the game " \
                      "runs. A sprite with `over_picture: true` shows over a painted screen, as on the " \
                      "Advance. The painted picture uses one of the four lists of colours and most of " \
                      "the video memory. So the sprites over it have three lists, and room for 350 " \
                      "different 8×8 squares of picture. If they need more, the build stops and says " \
                      "so.", limits: [
            refused_part(:turning,
                         "a Genesis cannot turn or resize a sprite. To fix this, draw the turns as poses.", because: :hardware,
                         source: "plutiedev, \"Rotating sprites\"")
          ]),
          draw_in_order: works,
          hide_sprites: works("on the next frame, no sprite shows. On the frame after, every sprite shows where it is."),
          picture_groups: works,
          pool: works("its sprites' pieces count towards the 80."),
          box: works,

          # --- backgrounds and layers ---
          tiles: works("tiles of fifteen colours each and see-through, from one of the four lists."),
          background: works("two backgrounds at a time, scrolled and changed as on the Advance. " \
                            "With `first_color_solid: true`, a tile's place 0 shows the first colour of its list, as on the Game Boy Color. " \
                            "Changing the colours of such a background (`recolor`, `draw_with`) is refused: this build does not make it yet, nor `cells_in_front: true` on it where a sprite is in the game or another background is in front. " \
                            "`above_row:` is " \
                            "refused: this build does not make it yet. `hide` and `show` are refused: this build " \
                            "does not make them yet. `show_only_inside` is refused: a Genesis " \
                            "cannot hide a background outside a box. Its window plane takes the place of one " \
                            "background in whole cells from an edge of the screen, and does not hide an " \
                            "ordinary background. A map can be bigger than 64 tiles across or down, up to 8192 " \
                            "each way, or a background can have maps of different sizes. The maps stay in the " \
                            "cartridge, and the tiles come onto the screen as the view moves. `set_tile` can write " \
                            "up to 255 different tiles to such a map. Work memory keeps only the changes, " \
                            "a few bits for each tile of the map: a map of 300 by 64 tiles takes about 5K with up to 3 " \
                            "different tiles written, 10K with up to 15, and 19K with up to 255. `rotate` and `scale` are " \
                            "refused: a Genesis cannot turn a background. A `scroll_each_row` block runs for " \
                            "all 224 rows each pass. A Genesis writes the tiles that `set_tile` changes " \
                            "between frames, up to a screen of them (1120) in one pass. If a pass changes more " \
                            "than about 400 tiles, change the rows from the top down, or change them over two " \
                            "passes. If you do not, one frame can show part of the change. In a pass that also " \
                            "changes a map (`show_map`), tiles changed here and there can show in part from " \
                            "about 100. In a game with recordings, a map bigger than about a screen can show " \
                            "for one frame without the tiles changed in the same pass. If a pass changes more " \
                            "than 1120, each 1120 are written while the pass runs, in the order the game " \
                            "changed them. `held: true` changes nothing on a Genesis. With " \
                            "`cells_in_front: true`, each cell that the map marks is in front of every " \
                            "sprite, as the console draws a cell with its priority bit set.", limits: [
            refused_part(:solid_first_color_recolored,
                         "this build does not change the colours of a background that shows its first colour yet.", because: :not_made),
            refused_part(:solid_first_color_in_front,
                         "this build does not draw a background with both `first_color_solid: true` and `cells_in_front: true` yet, " \
                         "where a sprite is in the game or another background is in front of it.", because: :not_made),
            refused_part(:sprite_behind,
                         "this build does not draw a sprite behind a background yet.", because: :not_made),
            refused_part(:turning_background,
                         "it cannot turn or resize a background. To fix this, take away " \
                         "`rotate!` and `scale`, or draw each size or turn as a picture of its " \
                         "own.",
                         because: :hardware,
                         source: "plutiedev, \"VDP register reference\"")
          ]),
          status_bar: refused("this build does not make a status bar yet. To fix this, show the " \
                              "numbers with sprites, or leave `:genesis` out of `consoles:`.", because: :not_made),
          canvas: works,
          tile_pictures: works,
          sprite_tiles: refused("this build does not make it yet. The console can draw poses from tiles the game loads. " \
                                "To fix this, build the game for the Game Boy Advance alone for now (`consoles: %i[gba]`).",
                                because: :not_made),
          layers: works("a layer holds a background or sprites. A layer cannot be see-through: a Genesis " \
                        "cannot mix one layer into another, so `transparency:`, `shows:`, `shows_behind:` and " \
                        "`subtract: true` are refused. Its shadow and highlight make a cell or a sprite darker or " \
                        "brighter by one fixed step. They cannot take one layer away from another.", limits: [
            refused_part(:see_through,
                         "it cannot show one layer through another, and it cannot take one " \
                         "layer away from another. To fix this, take out `transparency:`, " \
                         "`shows:`, `shows_behind:` and `subtract: true`.",
                         because: :hardware,
                         source: "plutiedev, \"Shadow/highlight\"")
          ]),
          layer: works("see `layers`."),

          # --- text ---
          draw_text: works("painted on a painted screen; on a tiled one words are sprites of up to 32 pixels " \
                           "and each digit of a number is a sprite. They count towards the 80, with 20 sprites " \
                           "and 320 pixels to a row."),
          draw_number: works("see `draw_text`."),
          font: works("a font of the game's own pictures (`pictures:` or `strip:`) draws each character as its " \
                      "picture: a `blit` on a painted screen, a sprite on a tiled one."),
          text_width: works,
          text_height: works,
          menu: works("see `draw_text` for what its rows are made of."),

          # --- numbers and logic ---
          var: works("a variable is the same 32-bit whole number as on the Advance."),
          save_var: works("kept in battery-backed RAM on the cartridge."),
          save_data: works("kept in battery-backed RAM on the cartridge."),
          save_list: works("see `save_data`."),
          part: works, start_over: works,
          clock: refused("this build does not read a clock on a Genesis yet. Ask the player for the time on a " \
                         "screen of the game's own, if the game needs it.", because: :not_made),
          saves_keep_everything: works,
          list: works,
          func: works("`fast:` means nothing on a Genesis, which runs all of its code alike."),
          call: works,
          scene: works("see `func` for `fast:`."),
          uses: works("a pack's verbs are verbs of the game's own, and each one has its answer here."),
          data_pack: works("the cartridge holds what each slot holds, as if the game had written it."),
          table_groups: works("the cartridge holds every table in reach the whole time, so `load` reads nothing and costs nothing."),
          shell_screen: works("the cartridge holds nothing of it. Only a build as a shell shows a first screen."),
          dump_func: refused("this build does not list a routine's code for a Genesis yet.", because: :not_made),
          entry: refused("`entry` is raw ARM for the Advance's processor, which a Genesis does not have.",
                         because: :hardware, source: "plutiedev, \"Multiplication and division\" (the 68000)"),

          # --- input ---
          held: works("the buttons a Genesis pad has: `:a`, `:b`, `:c`, `:start` and the D-pad, and `:x` and `:y` on a six-button " \
                      "pad. On a three-button pad, `:x` and `:y` are never held. A Genesis pad has no `:select`, `:l` or `:r`: " \
                      "use `:c` and `:start` for them. The six-button pad's Z and Mode buttons cannot be read. `player: 2` reads " \
                      "the second pad. `player: 3`, `player: 4` and `player: 5` read the pads in a Sega Team Player in " \
                      "the second port. `player: :any` reads all of them. The build refuses `player: 6` or more, " \
                      "and `players:` more than 5, because it reads five pads. If no Team Player is " \
                      "connected, players 3, 4 and 5 hold no buttons."),
          pressed: works("see `held`."),
          pulled: works("0 or 100. Each button of a Genesis pad is on or off, so a button reads 100 while it is held " \
                        "and 0 when it is not. It has no `:l2` or `:r2`, and the build refuses them as `held` does."),
          max_players: works,
          drawing_for_local_player: works("the player is always 1: a cartridge is played by one person."),
          mark: works("the mark is one more of the console's sprites, shown over the sprite it marks."),
          players_connected: works("1 at the start. A player is connected from the first frame that one of their " \
                                   "buttons is down. Then the player stays connected. Players 3, 4 and 5 can connect " \
                                   "only through a Sega Team Player in the second port. If no Team Player is " \
                                   "connected, the count is 1 or 2."),
          rumble: works("nothing is felt. A Genesis cartridge has no rumble motor, so the game plays the same " \
                        "without it."),
          computer_keys: works(Answers::COMPUTER_ONLY), computer_gamepad: works(Answers::COMPUTER_ONLY),

          # --- randomness ---
          seed: works, randomize: works, roll: works, rand: works, chance: works, random_numbers: works,

          # --- sound and music ---
          "sound:": works(limits: [
            refused_part(:main_volume,
                         "the sound chips of a Sega Genesis have no main volume. A game for other consoles too names " \
                         "them, as in `sound: { main_volume: { gba: 0.5 } }`.",
                         because: :hardware, source: "plutiedev, \"YM2612 registers\"")
          ]),
          define_sound: works("a Genesis plays a square on its PSG, which has three square voices. Each square is " \
                              "half up and half down, so `duty:` is not heard, and a PSG voice sounds from both " \
                              "speakers. A fade or a swell moves in the same time as on the Advance. The lowest " \
                              "square note is 109 Hz."),
          beep: works("see `define_sound`."),
          noise: works("a hiss is played on the PSG's noise voice, and `metallic:` is its rattle."),
          wave: works("a Genesis has no wave voice: the first voice of its FM chip plays each waveform as a tone of " \
                      "its own, the first four harmonics of the waveform."),
          stop_wave: works,
          song: works("see `define_sound` for the square and wave voices. A wave part between the speakers " \
                      "(`pan -0.7`) plays from one speaker if that side is two or more times as loud as the other " \
                      "side. If not, it plays from both speakers. A part that plays a recording plays from the " \
                      "left speaker, the right speaker or both, the nearest to where `pan` puts it, by the same " \
                      "rule: the DAC plays through the FM chip's sixth voice, which has a switch for each speaker. " \
                      "For its loudness, see `sample`. A part can play an FM instrument (`plays:` an `FMInstrument`, " \
                      "or `instrument:` on a note), which names the four operators, the algorithm and the feedback in the " \
                      "YM2612's own numbers: a song has up to six such parts, each on a voice of the FM chip of its own, " \
                      "in the order written, with its volume, vibrato and transpose, and `pan :left`, `:right` or `:center` (the chip routes each FM voice to the left speaker, the right or both). A song with FM parts cannot have a " \
                      "`wave` in the game, nor six FM parts beside a recording (the DAC takes the sixth voice), and " \
                      "sound effects play beside FM parts and never take an FM voice. A note on an FM part can slide its pitch (`slide_up:`, `slide_down:`), as a note on the first square part does, on a voice of its own. This build does not make an effect that plays an FM instrument yet. A part can loop on its own (`length:` and `loop_from:` on a Score part, with `exact_loop: true` keeping each part's fraction of a frame), each part at a length of its own, and the cartridge keeps each part's notes once in its song table."),
          play_song: works,
          stop_music: works,
          hold_music: works,
          release_music: works,
          music_volume: works,
          fade_music_in: works,
          fade_music_out: works,
          sound_driver: works("#{Answers::DRIVER_RATE} A request with `now: true` starts at the call. " \
                              "`effects_start: :on_next_tick`, `silent_music_stops_ticks: true`, `effects_at_once:` and a request's " \
                              "`sent_after_rows:` are refused: this build does not make them yet."),
          sound_driver_clock: refused(Answers::CLOCK_NOT_MADE, because: :not_made),
          songs: works("see `song`. #{Answers::GLIDES_CARRY_ON} It moves to the nearest speaker, as `song` says, and its " \
                       "new loudness is not heard, as no recording's is. #{Answers::NOTE_VOICES_NOT_UNDER_VOLUME} " \
                       "A part that plays a recording works with the music volume: the log has its loudness as each note " \
                       "starts and again when the music volume moves while the note sounds, and no recording is scaled. " \
                       "The sound processor's memory holds a small program, and a recorded part with the music volume leaves " \
                       "little room in it: a game that goes over (a `wave`, or a glide and a `beep`, beside them) is refused, " \
                       "and the message says by how many bytes."),
          sound_effects: works("see `song`. A recording has no shape here, so a part's next note takes its " \
                               "voice whether or not the effects say `cuts_own_notes: true`, and a note stops at its end whatever " \
                               "`note_fade_out:` says."),
          sample: works("a recording is played on the FM chip's sixth voice, which can play a recording of eight " \
                        "bits. The sound processor sounds about 13300 samples a second, and plays each recording at " \
                        "the rate it was recorded at. Only one recording plays at a time, and a play while one " \
                        "sounds is not heard. To start a recording again while it sounds, stop it first: " \
                        "`boom.stop`, then `boom.play`. A recording cannot have a shape (`envelope:`). #{RECORDING_LOUDNESS} " \
                        "An instrument made with `fm:` is not a recording here: the FM chip makes it, on a " \
                        "voice of its own for each note, at the volume of the play. So its notes sound together. " \
                        "A chord of more notes than there are voices plays its first notes. " \
                        "A game that uses `sound_driver` still plays it as a recording: a new note cuts off the last. " \
                        "The chip has only certain rates, so a brightness fade can be a fifth longer or shorter " \
                        "than `brightness_lasts:` asks. " \
                        "When the songs use every voice, a note borrows one, and that part of the tune is " \
                        "silent while the note sounds. So over a full song a chord plays only its first note.", limits: [
            refused_part(:shaped_recording,
                         "this build does not shape a recording yet. To fix this, take out the " \
                         "`envelope:`.",
                         because: :not_made)
          ]),
          instrument: works("see `sample`."),
          chip_song: works("it plays as the recording the log's writes make (see `sample`), since the console has no AdLib card."),
          chip_effect: works("see `chip_song`.")
        })

        # The verbs, or [verb, part]s, that each part of Backends::Genesis::Lowering::NOT_LOWERED_YET
        # keeps a game from using: each is answered as not made yet.
        VERBS_NOT_MADE_YET = Ractor.make_shareable({
          "the status bar" => %i[status_bar],
          "sprite tiles the game loads" => %i[sprite_tiles],
          "layers see-through" => %i[],
          "a sound driver clock that changes" => %i[sound_driver_clock]
        })

        # What .claude/dsl/sega-genesis.md says: every answer, in the order ANSWERS gives them, and
        # what the Genesis's build does not make yet — +not_yet+, the lowering's own list of the
        # program's kinds it refuses for now, by what they are part of (Kit#answers_page).
        def self.reference(not_yet: {})
          <<~MARKDOWN
            # The Sega Genesis — what every verb does there

            A game built for the Genesis too (`VBlank.game "NAME", consoles: %i[gba genesis]`, then
            `vblank build`, which makes a cartridge for each console, or `--console genesis` for the
            Genesis's alone) is the same game on another machine: a 320×224 screen (`screen_width`,
            `screen_height`), 80 pieces of sprites up to 32×32 each (20 on a row of the screen), backgrounds of tiles, colours
            of nine bits and four lists of sixteen. Every verb has one of three answers there:

            - **works** — the same game, played the same way.
            - **partly** — the verb works, but for the parts listed under it.
            - **refused** — the build stops before anything is made, naming the hardware the Genesis
              lacks and what to use instead. Nothing is shown differently.

            The Advance's answers are in `.claude/dsl/game-boy-advance.md`.

            #{answer_lines.join("\n")}

            ## Not made yet

            #{not_yet_words(not_yet)}

            Parts of the picture are refused the same way, naming the part:

            #{UNMADE_PICTURE.map { |part| "- #{part}" }.join("\n")}
          MARKDOWN
        end

        # What the Genesis's build refuses of the picture as not made yet, though the console could
        # show it (Lowering::Picture#refuse_unmade_picture!). Those are checks over a whole game
        # rather than kinds of step, so the page cannot read them from the lowering's list.
        UNMADE_PICTURE = [
          "a sprite's pose drawn from sprite tiles the game loads (`sprite_tiles`)",
          "a game with both a painted (bitmap) screen and a tiled one",
          "a background on a painted (bitmap) screen",
          "a sprite behind a background, or put in a layer behind one (`put_in_layer`)",
          "a scene's own background in a layer behind one every screen shows",
          "a `screen ... backdrop:` of a scene's own on a painted screen, or anywhere but in a scene's own lines",
          "background tiles that are not 8×8, or a map of more than 32 rows on one screen with a shorter one",
          "more lists of colours than the console's four",
          "a sprite's picture painted as the game runs (`image ..., from:` an Array), and tiles of 16x16 painted so"
        ].freeze

        # What the page says of the steps the Genesis's build does not make yet.
        def self.not_yet_words(not_yet)
          return "The build for the Genesis makes every kind of step that the answers above do not refuse." if
            not_yet.empty?

          "An answer above is what the Genesis does with a verb. The build for it is still growing,\n" \
            "and a game that reaches one of these steps is refused, naming the step, until it is made:\n\n" +
            not_yet.map { |part, kinds| "- #{part}: #{kinds.map { |kind| "`#{kind}`" }.join(', ')}" }.join("\n")
        end
      end
    end
  end
end
