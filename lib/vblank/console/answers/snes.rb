# frozen_string_literal: true

module VBlank
  module Console
    module Answers
      # What every verb does on a Super Nintendo (Console::Answers says what an answer is).
      #
      # The Super Nintendo came out a decade before the Advance and is in many ways the bigger
      # machine: a 256×224 screen, 128 sprites, backgrounds of up to sixteen colours a tile from
      # eight lists, 128K of work memory and a sound chip that plays recordings on eight voices.
      # What it lacks is the Advance's painted screen (every picture is tiles), a sprite that turns
      # or resizes, more than one layer that turns, and the Advance's square, wave and noise voices.
      #
      # A game names which consoles it is for (`VBlank.game "PONG", consoles: %i[gba snes]`), and is
      # laid out from `screen_width` and `screen_height` rather than from 240 and 160, so the same
      # game fills each screen.
      #
      # An answer here is what the console's hardware does. What the Super Nintendo's build does not
      # make yet is the lowering's own list (Backends::SNES::Lowering::NOT_LOWERED_YET), which the
      # page shows under its own heading and the build refuses by name.
      module SNES
        extend Answers

        PAGE = ".claude/dsl/super-nintendo.md"

        PLAIN = "the same as on the Advance."

        ANSWERS = Ractor.make_shareable({
          # --- building, the screen and settings ---
          screen: works("`screen :tiled` and `screen :bitmap` work. A Super Nintendo has no painted " \
                        "screen, so a painted (bitmap) screen is made of tiles internally. " \
                        "`tear_free: true` keeps one picture, because the picture is copied to the " \
                        "console whole before it shows. `screen :rotozoom` is refused: the build does " \
                        "not use the one layer a Super Nintendo can turn. `screen :bitmap, pixel_size: 2` " \
                        "shows each pixel of the game's 128×112 picture as a square of four. The build " \
                        "keeps the picture as one byte for each pixel. It shows the picture on the layer " \
                        "that can turn, at twice its size. Then a change to the picture copies a quarter " \
                        "of the bytes, or fewer. `shown_rows:` works: the rows outside the range are black. The screen is " \
                        "off on those rows, so the build copies the picture to video memory on those " \
                        "rows and in the gap after each picture. Then a picture that changes many tiles " \
                        "in each pass shows sooner. With `pixel_size: 2` the rows are rows of the small " \
                        "picture.", limits: [
            refused_part(:turning_screen,
                         "this build does not use the layer that can turn yet. To fix this, " \
                         "use `screen :tiled`.",
                         because: :not_made)
          ]),
          setting: works,
          feature?: works,
          built_for_computer?: works("false on a cartridge."),
          console: works("it gives this console's own numbers (see `screen.md`)."),
          built_for?: works("true when asked about :snes."),
          screen_width: works("256 on a Super Nintendo. 128 with `pixel_size: 2`."),
          screen_height: works("224 on a Super Nintendo. 112 with `pixel_size: 2`."),
          border: works("it does nothing on a Super Nintendo, which shows the game's screen whole."),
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
          screen_spot: works("the console's own processor turns and projects the point."),
          draw_place: refused("Super Nintendo games drew places like this with a Super FX chip on the cartridge. " \
                              "This build does not draw a place on that chip or on the console's own processor yet.", because: :not_made),
          clear_screen: works,
          inside: works,
          grid: works,
          camera: works("a painted screen is the size of the screen, so moving the view over it shows " \
                        "black past the picture's edge. To move over a bigger world, use a tiled " \
                        "background and `scroll_to`. On a tiled screen the camera moves the backgrounds " \
                        "and the sprites together."),
          redraw_on_change: works("a painted screen is always shown whole, so a picture painted only on a change " \
                                  "never tears."),

          # --- fades, tints and screen effects ---
          fade: works("`fade` to black is the display's own brightness, in sixteen levels, and costs no time. " \
                      "`tint`, and `fade` to white, change the colours the console shows, not the picture. " \
                      "`inside:`, `outside:` and `under:` are refused: the build cannot fade part of the " \
                      "screen on a Super Nintendo.",
                      page_note: "`fade ..., by:` and `back_by:` move each of red, green " \
                                 "and blue by the same number of its 31, toward black also. " \
                                 "The display's brightness stays at full for them.", limits: [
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
          pixelate: works("the mosaic of a Super Nintendo puts the backgrounds in blocks, but it cannot put " \
                          "the sprites in blocks. If a game pixelates, it must write `sprites: false` " \
                          "(`pixelate 8, sprites: false`). Then the sprites stay as drawn. Without it, the " \
                          "build refuses the game. A status bar stays as drawn, unless the game writes " \
                          "`status_bar: true`. Each block shows the colour of its first pixel. The blocks " \
                          "start at the top left of the screen. On a screen split by a status bar or by a " \
                          "background held above a row (`above_row:`), the blocks go on through the split " \
                          "and do not start again. If a block starts above a status bar in blocks, its rows " \
                          "in the bar show the bar's layer above the bar's top row. That part of the layer " \
                          "is empty unless the bar's map fills the whole layer, so the backdrop shows.", limits: [
            refused_part(:sprites_in_blocks,
                         "its mosaic reaches the backgrounds only. To fix this, you must write " \
                         "`sprites: false`.",
                         because: :hardware,
                         source: "fullsnes, \"SNES PPU BG Control\", \"2106h - MOSAIC\"")
          ]),
          pixelate_in: works("see `pixelate`."),
          pixelate_out: works("see `pixelate`."),
          pixelate_size: works,
          spotlight: refused("this build does not darken the screen outside a light yet. " \
                             "Use `fade` to darken the whole screen. For a light that the game draws itself, " \
                             "use a layer that takes what is behind it away: " \
                             "`layer :light, shows: 100, shows_behind: 100, subtract: true`.", because: :not_made),
          iris_in: refused("the iris is the game's light closing, and this build does not make a light yet. " \
                           "Use `fade_out` and `fade_in`.", because: :not_made),
          iris_out: refused("see `iris_in`.", because: :not_made),
          iris_shut?: refused("see `iris_in`.", because: :not_made),
          pulse: refused("a Super Nintendo cannot resize a sprite. Draw the sprite's sizes as poses and " \
                         "`face` them in turn.", because: :hardware,
                         source: "fullsnes, \"SNES PPU Sprites (OBJs)\", \"OAM (Object Attribute Memory)\""),
          camera_follows: works,

          # --- pictures and sprites ---
          image: works("a sprite's picture holds fifteen colours and see-through, and a background's " \
                     "tiles sixteen colours, from lists of sixteen.", limits: [
            refused_part(:many_colors,
                         "a sprite's picture shows 15 colours and see-through.", because: :hardware,
                         source: "fullsnes, \"SNES PPU Sprites (OBJs)\": objects are always 16 colour"),
            refused_part(:many_colors_background,
                         "a background tile of this build shows 15 colours and see-through.", because: :not_made)
          ]),
          color: works,
          rgb: works,
          rgb8: works,
          colors: works("a list of colours holds sixteen places on a Super Nintendo, the first see-through " \
                        "on a sprite. The console holds eight lists for sprites and eight " \
                        "for backgrounds on each screen. If the sprites do not fit the 512 tiles of sprite " \
                        "memory with a copy of their pictures for each list they wear with `draw_with`, the " \
                        "build first uses the tiles of the picture for each copy, with a palette for each " \
                        "list. It cannot do this for a list that shows two colours where the picture has one. " \
                        "If the sprites still do not fit, the build keeps one set of pictures for all those lists."),
          recolor: works("a list told to hold other colours keeps a palette to itself, so a game can " \
                       "change eight lists of backgrounds on each screen and eight of sprites. A list of " \
                       "sprites counts only on the screens whose sprites draw with it, and the colours " \
                       "of a sprite's own picture count only on the screens that show it."),
          color_walk: works,
          colors_in_use: works,
          colors_name_of: works,
          mirror: works,
          upside_down: works,
          blit: works,
          sprite: works("a sprite is made of the console's pieces, 128 pieces at once. On any one row of " \
                      "the screen it shows 32 pieces, and 34 strips of them 8 pixels wide. If there are " \
                      "more, some are not shown: past 32 pieces on a row, the pieces furthest back; " \
                      "past 34 strips, the right side of the pieces in front; past 128 pieces, the " \
                      "pieces in front, on the whole screen. A sprite whose poses are drawn from " \
                      "different lists of colors shows each pose in the colors of its own list. It can " \
                      "draw all those lists with one other list (`draw_with({ hero: :white, cape: " \
                      ":white })`). Four squares of 8×8 in a square are one piece of 16×16. A square whose left or right half is see-through " \
                      "stays as its pieces of 8×8. It then uses one strip less on each of its rows, and one piece " \
                      "of the 128 more. Where the sprites of one screen, pools and text too, can pass 128, such a " \
                      "square stays whole. The build " \
                      "puts those pieces where a picture takes the fewest, with no row of the picture " \
                      "wider than on the grid of 16 from its corner, so a screen of big sprites fits. " \
                      "If the tiles do not fit that way, it puts them on the grid. " \
                      "A picture given with `pieces:` is those pieces, one each, 16×16 " \
                      "pieces too, wherever they sit. No error shows as the game runs when a piece is " \
                      "not shown. The build warns when the sprites one screen declares pass 128, and " \
                      "when it gives up the squares of 16×16 to fit the tiles. On a screen whose " \
                      "pictures do not all fit as squares, the pictures that fit keep their squares, " \
                      "and the build names the pictures that do not and the rows they add. It does not " \
                      "count pools or letters of text. A sprite with `over_picture: true` shows over a " \
                      "painted screen. The painted screen uses most of the video memory, so those " \
                      "sprites have room for 124 different 8×8 squares of picture. Each list of colours " \
                      "that they use takes 16 of the 256 colours of the painted screen. If the game " \
                      "paints too many colours or its sprites use too many squares, the build stops and " \
                      "says so. The build refuses such a sprite on a Super FX cartridge: it does not " \
                      "make that yet.", limits: [
            refused_part(:turning,
                         "a Super Nintendo cannot turn or resize a sprite. To fix this, draw the turns as poses.", because: :hardware,
                         source: "fullsnes, \"SNES PPU Sprites (OBJs)\", \"OAM (Object Attribute Memory)\""),
            refused_part(:in_front,
                         "this build does not make that yet: it draws no sprite over a background cell " \
                         "marked in front. To fix this, take away `in_front: true`.", because: :not_made),
            refused_part(:followed_lists,
                         "this build does not make a sprite whose pictures have different `colors:` lists follow them yet.", because: :not_made),
            refused_part(:painted_draw_with,
                         "this build does not make a picture painted from a list and drawn with other colours (`draw_with`) yet.", because: :not_made)
          ]),
          draw_in_order: works,
          hide_sprites: works("on the next frame, no sprite shows. On the frame after, every sprite shows where it is."),
          picture_groups: refused("this build does not make groups of pictures yet. To fix this, build the game for the " \
                        "Game Boy Advance alone for now (`consoles: %i[gba]`).", because: :not_made),
          pool: works("its sprites count towards the 128."),
          box: works,

          # --- backgrounds and layers ---
          tiles: works("tiles of sixteen colours each."),
          background: works("two backgrounds at a time, and a status bar or a background held above a row beside " \
                            "them. A screen with three backgrounds and neither among them is refused before the " \
                            "build. The backgrounds are scrolled and changed as on the Advance. " \
                            "With `first_color_solid: true`, a tile's place 0 shows the first colour of its list, as on the Game Boy Color. " \
                            "A sprite behind such a background is refused, and so is changing its colours (`recolor`, `draw_with`): " \
                            "this build does not make them yet, nor `cells_in_front: true` on it where a sprite is in the game or another background is in front. " \
                            "With `cells_in_front: true`, each cell that the map marks is in front of every sprite, as the console draws a cell with its priority bit set. This build does not make it yet with a sprite behind a background, in a see-through layer, or on a background held above a row beside two others. " \
                            "A map bigger than " \
                            "64×64 cells, or maps of different sizes, are brought into view as the view moves, up to " \
                            "8,192 cells each way. The maps `set_tile` changes fit in two halves of work memory, one " \
                            "of 32,768 cells and one of about 23,000, and no map is in both. A big map on the " \
                            "third layer is refused: that layer's map holds one screen. `above_row:` " \
                            "keeps a background to the rows above that row, and takes no processor time as the " \
                            "screen is drawn. A game with it cannot have a status bar yet. With `alone: true`, the " \
                            "console shows only that background and the sprites above the row, so its see-through " \
                            "pixels show the backdrop. With `alone: :without_sprites`, the console shows only that " \
                            "background above the row, and no sprite. Beside two other " \
                            "backgrounds, the held background shows alone above its row, in tiles of 3 colours and " \
                            "see-through. It can change its colours with `draw_with`. Then each place of a list " \
                            "that its tiles use takes one colour of the layer's 8 lists of 3. Only one " \
                            "background on that layer can use `draw_with`. " \
                            "Without `alone:`, it must be in front of the other backgrounds. Its " \
                            "tiles must have no see-through pixel. Each cell of its map that can show must have " \
                            "a tile. If not, the build refuses the game. A see-through layer can show below the row " \
                            "of the held background. Above that row, the console shows the held background as it is " \
                            "drawn, with no colour maths. If the held background has `alone: :without_sprites`, a " \
                            "sprite can be behind the held background in the stack. If not, a sprite behind the held " \
                            "background and a see-through layer of sprites are refused. The held background cannot " \
                            "be in a see-through layer. " \
                            "`show_only_inside` " \
                            "uses the console's windows, one for each of the two layers, and takes no processor time " \
                            "as the screen is drawn. `hide` and `show` use the same windows as a box with nothing in " \
                            "it. A background held to a box beside a see-through layer, or on the " \
                            "third layer, is refused: this build does not make it yet. `rotate` and " \
                            "`scale` are refused: the build does not use the one layer a Super Nintendo can turn. " \
                            "A background can be drawn from 16×16 tiles, which the console draws itself, as well as 8×8. " \
                            "A cell of its map is then one 16×16 tile. A `scroll_each_row` block runs for all 224 rows " \
                            "each pass, so a block that reads a table can take more than a frame. If a block only " \
                            "compares the row with numbers, as `row >= 68 ? a : b` does, it runs once for each band of " \
                            "rows, and the game keeps up. A scene can bend a background of its own. The rows go straight " \
                            "when that scene leaves. A block with no statement and no `?` takes none of the frame " \
                            "while that scene is away. Any other block runs as usual, because it can change a number. " \
                            "`held: true` changes nothing: a Super Nintendo writes its video memory only between " \
                            "frames, so the cells a pass changes with `set_tile` already show together.", limits: [
            refused_part(:changing_background_lists,
                         "this build does not make a background that draws with several lists of colors that the game changes yet.", because: :not_made),
            refused_part(:solid_first_color_behind_sprite,
                         "this build does not draw a sprite behind a background that shows its first colour yet.", because: :not_made),
            refused_part(:solid_first_color_recolored,
                         "this build does not change the colours of a background that shows its first colour yet.", because: :not_made),
            refused_part(:solid_first_color_in_front,
                         "this build does not draw a background with both `first_color_solid: true` and `cells_in_front: true` yet, " \
                         "where a sprite is in the game or another background is in front of it.", because: :not_made),
            refused_part(:turning_background,
                         "this build does not use the layer that can turn yet. To fix this, " \
                         "take away `rotate!` and `scale`, or draw each size or turn as a " \
                         "picture of its own.",
                         because: :not_made)
          ]),
          status_bar: works("beside one background, the bar is one of the two background layers. Beside two " \
                            "backgrounds, or beside a sprite behind a background, the bar is on the third layer. " \
                            "That layer has tiles of four colours. Then each " \
                            "tile of the bar must show 3 colours or fewer, and all its tiles together use 8 lists " \
                            "of 3 colours or fewer. The game then has room for 960 background tiles, not 1024. " \
                            "On the third layer, a bar of 16×16 tiles " \
                            "and a bar of tiles painted as the game runs are refused: this build does not make them yet. " \
                            "`set_tile` with `now: true` is refused: " \
                            "a Super Nintendo writes its video memory only between frames, so a change " \
                            "shows on the frame after the pass."),
          canvas: works,
          tile_pictures: works("pictures of 8×8 or 16×16, each change one copy from the cartridge, however many cells show " \
                               "the tile. A group must fit one bank of the cartridge."),
          sprite_tiles: refused("this build does not make it yet. The console can draw poses from tiles the game loads. " \
                                "To fix this, build the game for the Game Boy Advance alone for now (`consoles: %i[gba]`).",
                                because: :not_made),
          layers: works("a layer holds a background or sprites. A layer of backgrounds can be half " \
                        "see-through, over a background that covers the whole screen: `transparency:` " \
                        "from 50 to 56, or `shows: 50, shows_behind: 50`. It can also be added to what is " \
                        "behind it: `shows: 100, shows_behind: 100`, and there `shows_behind:` can be a " \
                        "number the game changes between 100 and 0, which turns the layer solid in one " \
                        "frame. A number between shows as 100. With `subtract: true`, the layer takes what is " \
                        "behind it away by the same amounts: half of each, or all of each. Each colour stops " \
                        "at black. A Super Nintendo mixes one layer into another only by half, by adding or " \
                        "by subtracting, never by the Advance's sixteen steps, so other amounts are refused."),
          layer: works("see `layers`."),

          # --- text ---
          draw_text: works("painted on a painted screen; on a tiled one each letter is a sprite, so they " \
                           "count towards the 128, 34 pieces to a row."),
          draw_number: works("see `draw_text`."),
          font: works("a font of the game's own pictures (`pictures:` or `strip:`) draws each character as its " \
                      "picture: a `blit` on a painted screen, a sprite on a tiled one."),
          text_width: works,
          text_height: works,
          menu: works("see `draw_text` for what its rows are made of."),

          # --- numbers and logic ---
          var: works("a variable is the same 32-bit whole number as on the Advance."),
          save_var: works("kept in 32K of battery-backed RAM on the cartridge. A cartridge with a Super FX chip " \
                          "keeps 64K, in RAM of its own beside the chip's."),
          save_data: works("kept in 32K of battery-backed RAM on the cartridge. A cartridge with a Super FX chip " \
                           "keeps 64K, in RAM of its own beside the chip's. Records that need more than the " \
                           "cartridge keeps are refused, naming the bytes they need."),
          save_list: works("see `save_data`."),
          part: works, start_over: works,
          clock: refused("this build does not read a clock on a Super Nintendo yet. Ask the player for the " \
                         "time on a screen of the game's own, if the game needs it.", because: :not_made),
          saves_keep_everything: works,
          list: works,
          func: works("`fast:` means nothing on a Super Nintendo, which runs all of its code alike. `on_chip: true` " \
                      "runs the routine on a Super FX cartridge's chip (sums, fractions, `if`, loops, tables, lists " \
                      "and a copy from a table into one, and calls of other `on_chip` routines; any other step is refused)."),
          call: works,
          scene: works("see `func` for `fast:`."),
          uses: works("a pack's verbs are verbs of the game's own, and each one has its answer here."),
          data_pack: works("the cartridge holds what each slot holds, as if the game had written it."),
          table_groups: works("the cartridge holds every table in reach the whole time, so `load` reads nothing and costs nothing."),
          shell_screen: works("the cartridge holds nothing of it. Only a build as a shell shows a first screen."),
          dump_func: refused("this build does not list a routine's code for a Super Nintendo yet.",
                             because: :not_made),
          entry: refused("`entry` is raw ARM for the Advance's processor, which a Super Nintendo does not have.",
                         because: :hardware, source: "SNESdev Wiki, \"65C816\""),

          # --- input ---
          held: works("the ten buttons the Advance has, and `:x` and `:y`: a Super Nintendo controller has " \
                      "twelve. `player: 2` reads the second controller. `player: 3` and `player: 4` read the " \
                      "controllers in a Super Multitap in the second port. `player: :any` reads all of them. The " \
                      "build refuses `player: 5` or more, and `players:` more than 4, because it reads four " \
                      "controllers. If no Multitap is connected, players 3 and 4 hold no buttons."),
          pressed: works("see `held`."),
          pulled: works("0 or 100. Each button of a Super Nintendo controller is on or off, so a button reads 100 " \
                        "while it is held and 0 when it is not. It has no `:l2` or `:r2`, and the build refuses them as " \
                        "`held` does."),
          max_players: works,
          drawing_for_local_player: works("the player is always 1: a cartridge is played by one person."),
          mark: works("the mark is one more of the console's sprites, shown over the sprite it marks."),
          players_connected: works("1 at the start. A player is connected from the first frame that one of their " \
                                   "buttons is down. Then the player stays connected. Players 3 and 4 can connect " \
                                   "only through a Super Multitap in the second port. If no Multitap is connected, " \
                                   "the count is 1 or 2."),
          rumble: works("nothing is felt. A Super Nintendo cartridge has no rumble motor, so the game plays " \
                        "the same without it."),
          computer_keys: works(Answers::COMPUTER_ONLY), computer_gamepad: works(Answers::COMPUTER_ONLY),

          # --- randomness ---
          seed: works, randomize: works, roll: works, rand: works, chance: works, random_numbers: works,

          # --- sound and music ---
          "sound:": works(Answers::MAIN_VOLUME_SETS_CHIP),
          define_sound: works("a Super Nintendo has no square voice: its sound chip plays recordings, so the " \
                              "square is played as a recording of one. The sound chip cannot make a note above " \
                              "16000 Hz, so a higher note plays at 16000 Hz."),
          beep: works("see `define_sound`."),
          noise: works("a hiss is played on the sound chip's own noise. The sound chip has no metallic noise, " \
                       "so a metallic hit is played as a recording of one. The sound chip's noise is at most " \
                       "32000 steps a second, so a :high hiss is lower than on the Game Boy Advance."),
          wave: works("a Super Nintendo has no wave voice: its sound chip plays recordings, so it plays each " \
                      "waveform as a recording. A note above 4000 Hz plays at 4000 Hz."),
          stop_wave: works,
          song: works("see `define_sound` for the square and wave voices. " \
                      "#{Answers::NEAREST_SIDE} #{Answers::RECORDINGS_WHERE_PANNED} #{Answers::NO_FM_PARTS}"),
          play_song: works,
          stop_music: works,
          hold_music: works,
          release_music: works,
          music_volume: works,
          fade_music_in: works,
          fade_music_out: works,
          sound_driver: works("#{Answers::DRIVER_RATE} " \
                              "Every setting, `effects_start: :on_next_tick` and `silent_music_stops_ticks: true` " \
                              "too, and a request's `sent_after_rows:`, played by the program on the sound CPU. A request with " \
                              "`now: true` is sent at the call, and the driver's next wake takes it up. `effects_at_once:` works " \
                              "too, with `effects_start: :on_next_tick` as well. A game that names none gets the most the " \
                              "program can work in one wake, where its effects asked at once do not fit one. Where even so, or with " \
                              "a number the game names, a wake can run past its tick, the build warns that the sound can fall behind."),
          sound_driver_clock: refused(Answers::CLOCK_NOT_MADE, because: :not_made),
          songs: works("see `song`. #{Answers::GLIDES_CARRY_ON} #{Answers::NOTE_VOICES_NOT_UNDER_VOLUME} The songs " \
                       "stay in the cartridge, and the console reads their notes from there. They do not go into the " \
                       "sound chip's memory. A song can be longer than a bank of the cartridge: the notes go into " \
                       "as many banks as they need. Each note or rest takes 16 bytes, and a song that repeats " \
                       "keeps its notes two times. The songs of a game can have 65536 notes and rests. If they have " \
                       "more, the build stops and gives the number."),
          sound_effects: works("see `song`. A recorded note shaped by the chip's own bytes (`SNESEnvelope`), " \
                               "in a Score with `note_fade_out:`, ends by falling back to a GAIN that falls in even " \
                               "steps at the rate nearest that time, not by a key-off. #{Answers::NOTE_FADE_MIXED}"),
          sample: works("each recording plays on a voice of the sound chip. The sound chip has eight voices. Four " \
                        "always play recordings, and each of the other four does when the game never uses it for a " \
                        "beep, a wave, noise or a song's own part. If every one of those plays a recording, the next " \
                        "recording is not heard. It still ends or loops as on the Advance. A recording whose " \
                        "`envelope:` is the sound chip's own bytes (a `VBlank::Audio::SNESEnvelope`) has them " \
                        "written to its voice unchanged, and the sound chip shapes each note itself. A recording " \
                        "given in the sound chip's own format (`brr:`) is played byte for byte as given, from the " \
                        "loop point given (`brr_loop:`). A recording given as samples (`pcm:` or `from:`) plays " \
                        "at half the most the sound chip puts out, so that two at full scale fit together. One " \
                        "given as `brr:` is as loud as its bytes. The sound chip plays recordings from its own memory, which " \
                        "has room for less than 64 KB of them. Recordings that need more room can still fit when each " \
                        "scene plays recordings of its own. In a game with no scenes, each routine that `call mode` " \
                        "picks can play recordings of its own in the same way. Those go into the sound memory when " \
                        "the scene or routine starts, over the ones before, and the game stops for some frames while " \
                        "they go. A recording that more than one of them plays, or that a song plays, stays in the " \
                        "sound memory for all of the game. When the recordings do not fit, the build stops and gives " \
                        "the bytes they need and the room there is. When they fit, `vblank build` gives how much " \
                        "of the sound memory the game uses (`Sound memory: 47.8 KB of 64 KB`)."),
          instrument: works("see `sample`."),
          chip_song: works("it plays as the recording the log's writes make (see `sample`), since the console has no AdLib card."),
          chip_effect: works("see `chip_song`.")
        })

        # The verbs, or [verb, part]s, that each part of Backends::SNES::Lowering::NOT_LOWERED_YET
        # keeps a game from using: each is answered as not made yet.
        VERBS_NOT_MADE_YET = Ractor.make_shareable({
          "the picture" => %i[picture_groups],
          "sprite tiles the game loads" => %i[sprite_tiles],
          "a sound driver clock that changes" => %i[sound_driver_clock]
        })

        # What .claude/dsl/super-nintendo.md says: every answer, in the order ANSWERS gives them,
        # and what the Super Nintendo's build does not make yet — +not_yet+, the lowering's own list
        # of the program's kinds it refuses for now, by what they are part of (Kit#answers_page).
        def self.reference(not_yet: {})
          <<~MARKDOWN
            # The Super Nintendo — what every verb does there

            A game built for the Super Nintendo too (`VBlank.game "NAME", consoles: %i[gba snes]`, then
            `vblank build`, which makes a cartridge for each console, or `--console snes` for the Super
            Nintendo's alone) is the same game on another machine: a 256×224 screen (`screen_width`,
            `screen_height`), 128 sprites (34 pieces on a row of the screen), backgrounds of tiles, and
            lists of sixteen colours. Every verb has one of three answers there:

            - **works** — the same game, played the same way.
            - **partly** — the verb works, but for the parts listed under it.
            - **refused** — the build stops before anything is made, naming the hardware the Super
              Nintendo lacks and what to use instead. Nothing is shown differently.

            The Advance's answers are in `.claude/dsl/game-boy-advance.md`.

            #{answer_lines.join("\n")}

            ## Not made yet

            #{not_yet_words(not_yet)}
          MARKDOWN
        end

        # What the page says of the steps the Super Nintendo's build does not make yet.
        def self.not_yet_words(not_yet)
          return "The build for the Super Nintendo makes every kind of step that the answers above do not refuse." if
            not_yet.empty?

          "An answer above is what the Super Nintendo does with a verb. The build for it is still growing,\n" \
            "and a game that reaches one of these steps is refused, naming the step, until it is made:\n\n" +
            not_yet.map { |part, kinds| "- #{part}: #{kinds.map { |kind| "`#{kind}`" }.join(', ')}" }.join("\n")
        end
      end
    end
  end
end
