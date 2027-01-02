# frozen_string_literal: true

module VBlank
  module Console
    module Answers
      # WHAT EVERY VERB DOES ON DOS (Console::Answers says what an answer is).
      #
      # DOS is a PC of 1990 or so: a 486 (the program runs in 32-bit protected mode), a VGA card of
      # 256 colours and 320 × 200 pixels, an AdLib for music and a Sound Blaster for recordings. The
      # VGA card has no tiles and no sprites: it shows a picture kept in its memory, and the
      # processor writes every pixel of it. So a sprite is pixels the processor copies, a background
      # is a picture the processor draws, and the limit of sprites is time, not a table. Its colours
      # are a palette of 256, each six bits a channel. It has a clock chip, and its keyboard stands
      # for the pad.
      #
      # A game names which consoles it is for (`VBlank.game "PONG", consoles: %i[gba dos]`), and is
      # laid out from `screen_width` and `screen_height` rather than from 240 and 160, so the same
      # game fills each screen.
      #
      # An answer here is what the console's hardware does. What the DOS build does not make yet is
      # the lowering's own list (Backends::DOS::Lowering::NOT_LOWERED_YET), which the page shows
      # under its own heading and the build refuses by name.
      module DOS
        extend Answers

        PAGE = ".claude/dsl/dos.md"

        PLAIN = "the same as on the Advance."

        ANSWERS = Ractor.make_shareable({
          # --- building, the screen and settings ---
          screen: works("`screen :bitmap` and `screen :tiled` work: the processor draws both into a picture in " \
                        "memory that the VGA card shows. The game's screen is the card's whole picture, 320 × 200 " \
                        "in mode 13h (the variant :mode_x is 320 × 240; :vesa_640x480 is 640 × 480, which is not made " \
                        "yet), so a " \
                        "game laid out from `screen_width` and `screen_height` fills it. A painted picture has a " \
                        "colour of fifteen bits in each pixel, kept as one of 256 colours in the card's palette. " \
                        "`tear_free: true` changes nothing: every painted screen is drawn in memory and sent to the card " \
                        "between frames, so none tears, what a game paints once stays painted, and `late:` has nothing to decide. " \
                        "`screen :rotozoom` " \
                        "works too: the processor draws the turned background. `pixel_size: 2` is refused: the " \
                        "build does not show a painted screen bigger yet.", limits: [
            refused_part(:bigger_pixels,
                         "this build does not show a painted screen bigger yet. To fix this, " \
                         "take out `pixel_size:`, or give it only to a console that has it " \
                         "(`built_for?`).",
                         because: :not_made),
            refused_part(:given_up_rows,
                         "this build does not give up rows of the screen yet. To fix this, " \
                         "take out `shown_rows:`, or give it only to a Super Nintendo " \
                         "(`built_for?(:snes)`).",
                         because: :not_made)
          ]),
          setting: works, feature?: works,
          built_for_computer?: works("false on DOS."),
          console: works("it gives this console's own numbers (see `screen.md`)."),
          built_for?: works("true when asked about :dos."),
          screen_width: works("320 on DOS, or what the variant says."),
          screen_height: works("200 on DOS, or what the variant says."),
          border: works("it does nothing on DOS, which shows the game's screen whole."),
          wait_vblank: works("in a game loop, the sprites and scroll of a pass show on the frame after the wait. " \
                             "If a game writes the wait in a scene or an `if`, they show a frame later than that."),
          halt: works,
          debug_halt: works("the game stops there, as `halt` does; the program is not cut short."),
          game_loop: works,
          once_a_frame: works,
          frames_since_power_on: works,
          each_pass: works,
          hold_frame: works("a wait for the card's next retrace, as `wait_vblank` is."),
          every: works,
          after: works,
          repeat: works,
          timer: works("a timer ticks by the frame, as the interpreter counts it."),

          # --- drawing on a painted screen ---
          pixel: works,
          fill_rect: works,
          draw_rect_at: works,
          draw_column_at: works,
          place: works("a place is data in the program."),
          viewer: works("a viewer is variables."),
          change_picture: works("every picture the place lists is in memory from the start, so a change copies nothing."),
          shading: works("a shading is data in the program."),
          sunlight: works("the light of a place is data in the program. To draw the place is refused: see `draw_place`."),
          fog: works("the fog of a place is data in the program. To draw the place is refused: see `draw_place`."),
          screen_spot: works("the processor turns and projects the point. To draw the place is refused: see `draw_place`."),
          draw_place: refused("this build does not make 3D places yet. To fix this, take out `draw_place`, or " \
                              "leave `:dos` out of `consoles:`.", because: :not_made),
          clear_screen: works,
          inside: works,
          grid: works,
          camera: works,
          redraw_on_change: works,

          # --- fades, tints and screen effects ---
          fade: works("`fade` and `tint` change the palette the card shows, so the whole picture changes at once. " \
                      "A fade under a layer (`under:`) is refused: the card's 320 × 200 screen shows each pixel as one of " \
                      "256 palette colours and cannot mix a faded colour with one that is not. How a fade of part of the " \
                      "screen (`inside:`, `outside:`) is made is decided when that is made: until then the build " \
                      "refuses it and says so. " \
                      "`fade ..., by:` and `back_by:` move each of red, green and " \
                      "blue by the same number of its 31, in the same palette.", limits: [
            refused_part(:part_of_screen,
                         "this build does not fade part of the screen yet. To fix this, fade " \
                         "the whole screen: take out `under:`, `inside:` and `outside:`.",
                         because: :not_made)
          ]),
          tint: works("see `fade`."),
          fade_in: works,
          fade_out: works,
          flash_screen: works,
          fade_level: works,
          shake_screen: works,
          pixelate: works("each block is the colour of one of its pixels, drawn by the processor."),
          pixelate_in: works("see `pixelate`."),
          pixelate_out: works("see `pixelate`."),
          pixelate_size: works,
          spotlight: works("the card darkens nothing of its own, so the processor fills " \
                           "the picture it shows outside the light, and the game's picture " \
                           "stays as it was. A light that is fully black outside works: " \
                           "`dark: 100`, and `outside: :nothing`. A dark light keeps one of " \
                           "the card's colours for itself, black, so the game has one less. " \
                           "`outside: :nothing` keeps none.", limits: [
            refused_part(:partly_dark_light,
                         "this build does not make a partly dark light yet. To fix this, " \
                         "write `dark: 100`.", because: :not_made)
          ]),
          iris_in: works("the game's light closing and opening, fully black outside: " \
                         "see `spotlight`."),
          iris_out: works("see `iris_in`."),
          iris_shut?: works("see `iris_in`."),
          pulse: works("the processor draws the sprite bigger or smaller."),
          camera_follows: works,

          # --- pictures and sprites ---
          image: works("a picture is kept in memory, a byte a pixel, each a number into the " \
                     "card's palette of 256 colours, which shows 254 besides black, or 253 " \
                     "in a game with a dark light (`spotlight`). " \
                     "Pictures share the palette where their colours fit. A game with more " \
                     "colours than that builds when each of its scenes fits: the card gets " \
                     "the colours of the scene that ran last in each pass. For this, the " \
                     "game loop must pick every scene, by one number, and wait for one " \
                     "frame in each pass. One `case` straight in the game loop does this, " \
                     "and so do scene classes, whose `update` can be on any line of the " \
                     "game loop. Where the colours a scene leaves on the screen do not fit " \
                     "beside the next scene's, each scene must clear the screen, with " \
                     "`clear_screen` as a line of its own in it: not in an `if`, a `repeat` " \
                     "or a `func`, and above any `next` and any line that can stop the game. " \
                     "A scene that loads first clears nothing on the pass it arrives. A game " \
                     "that cannot do this is refused when it is built.",
                     limits: [
            refused_part(:painted_array,
                         "this build does not make a game that paints a sprite's picture from a list yet.", because: :not_made)
          ]),
          color: works("a colour has fifteen bits, as on the Advance. The card shows six bits of each channel, so " \
                       "every colour the game names is shown whole."),
          rgb: works("see `color`."),
          rgb8: works("see `color`."),
          colors: works("a list of colours holds 256 places on DOS, which is the card's whole palette."),
          recolor: works("the card has one palette for the whole screen, so each picture drawn with the " \
                       "list is kept once for each set of colours, and a sprite shows the set the list " \
                       "holds when it is next placed."),
          color_walk: works,
          colors_in_use: works,
          colors_name_of: works,
          mirror: works,
          upside_down: works,
          blit: works,
          sprite: works("a sprite is a picture the processor draws each frame, any size up to 256 × 256, " \
                      "front-most last. The limit is time: the build counts 256 shown at once. A sprite " \
                      "that turns or resizes is drawn by the processor too. A sprite whose poses are drawn from " \
                      "different lists of colors shows each pose in the colors of its own list.", limits: [
            refused_part(:followed_lists,
                         "this build does not make a sprite whose pictures have different `colors:` lists follow them yet.", because: :not_made)
          ]),
          draw_in_order: works,
          hide_sprites: works,
          picture_groups: works,
          pool: works,
          box: works,

          # --- backgrounds and layers ---
          tiles: works,
          background: works("with `first_color_solid: true`, a tile's place 0 shows the first colour of its list, as on the Game Boy Color. " \
                            "A sprite behind such a background is refused: this build does not make it yet. " \
                            "a background is a picture kept in memory, drawn by the processor at its scroll. " \
                            "`show_only_inside` holds it to a rectangle, `above_row:` keeps it to the rows above a row, with " \
                            "`alone:` as on any console, and a background that turns or resizes is drawn by the " \
                            "processor too.", limits: [
            refused_part(:cell_block,
                         "this build does not make a block of tiles set at once yet. To fix this, write each cell " \
                         "with `set_tile` or `set_cell`.", because: :not_made),
            refused_part(:changing_background_lists,
                         "this build does not make a background drawn from several lists of colours the game changes yet.", because: :not_made),
            refused_part(:solid_first_color_behind_sprite,
                         "this build does not draw a sprite behind a background that shows its first colour yet.", because: :not_made),
            refused_part(:cells_in_front,
                         "this build does not draw single cells of a background in front of the sprites yet.", because: :not_made),
            refused_part(:solid_first_color_turning_tiles,
                         "this build does not make tiles that take turns on a background that shows its first colour yet.",
                         because: :not_made)
          ]),
          status_bar: works("the bar is drawn by the processor from its top row down, over the backdrop, and the " \
                            "backgrounds are drawn only above it."),
          canvas: works,
          tile_pictures: works,
          sprite_tiles: works,
          layers: works("its 320 × 200 screen shows each pixel as one of 256 palette colours and mixes none, so " \
                        "`transparency:`, one layer seen through another, is refused. A layer's place in the stack " \
                        "works as on the Advance.", limits: [
            refused_part(:see_through,
                         "it cannot show one layer through another, because each pixel is one " \
                         "of 256 palette colors. To fix this, take out `transparency:`, " \
                         "`shows:`, `shows_behind:` and `subtract: true`.",
                         because: :hardware,
                         source: "FreeVGA, \"Accessing the VGA DAC Registers\"")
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
          save_var: works("kept in a file beside the program."),
          save_data: works("kept in a file beside the program: 32K, or as long as the records need."),
          save_list: works("see `save_data`."),
          part: works, start_over: works,
          clock: works("the PC's clock chip keeps the date and the time."),
          saves_keep_everything: works,
          list: works,
          func: works("`fast:` means nothing on DOS, which runs all of its code alike."),
          call: works,
          table_groups: works("the program holds every table in reach the whole time, so `load` reads nothing and costs nothing."),
          scene: works("see `func` for `fast:`."),
          uses: works("a pack's verbs are verbs of the game's own, and each one has its answer here."),
          data_pack: works("the program holds what each slot holds, as if the game had written it."),
          dump_func: refused("this build does not list a routine's code for a PC yet.", because: :not_made),
          entry: refused("`entry` is raw ARM for the Advance's processor, which a PC does not have.",
                         because: :hardware, source: "Intel 8088, the processor of the IBM PC (x86-16)"),
          sound_driver_clock: refused(Answers::CLOCK_NOT_MADE, because: :not_made),

          # --- input ---
          held: works("a game names the pad's buttons by the shared names: `:a` is Ctrl, `:b` Alt, `:l` Z, `:r` X, " \
                      "`:start` Enter, `:select` Right Shift, and the arrows are the D-pad. There is no `:x` or `:y`, " \
                      "and no joystick: the build reads the keyboard alone. `player: 2` is refused."),
          pressed: works("see `held`."),
          pulled: refused("this build does not read how far a button is pulled yet. To fix this, use `held`.",
                          because: :not_made),
          max_players: works,
          drawing_for_local_player: works("the player is always 1: a console is played by one person."),
          mark: works,
          players_connected: works("1."),
          rumble: refused("this build does not make rumble yet, and a keyboard has no motor. To fix this, " \
                          "leave `rumble` out when `built_for?(:dos)` is true.", because: :not_made),
          computer_keys: works(Answers::COMPUTER_ONLY), computer_gamepad: works(Answers::COMPUTER_ONLY),
          shell_screen: works("the program holds nothing of it. Only a build as a shell shows a first screen."),

          # --- randomness ---
          seed: works, randomize: works, roll: works, rand: works, chance: works, random_numbers: works,

          # --- sound and music ---
          "sound:": works("an AdLib card for music and effects, and a Sound Blaster for recordings. A main volume lowers every AdLib voice, the beep included."),
          define_sound: works("a beep is one FM voice of the AdLib's chip, a plain sine wave. The chip cannot make the width of " \
                              "a square wave, so `duty:` is not heard. A fade lowers the voice one step of loudness every few " \
                              "64ths of a second, as the other consoles' voices fade."),
          beep: works("see `define_sound`. A beep has an AdLib voice of its own, so it does not cut the second square part " \
                      "of a song as it does on the Advance."),
          noise: works("the AdLib has no noise voice. The processor mixes a hiss into the recordings the Sound Blaster plays."),
          wave: works("the waveform is played as a short recording of one wave on the Sound Blaster."),
          stop_wave: works,
          song: works("a song's two square parts and wave part play on the AdLib's FM voices, each a sine wave that holds " \
                      "at its loudness, or falls by the chip's own envelope where the note fades. A note's `vibrato:` moves the " \
                      "voice's pitch a frame at a time, as on the Advance, and a first square part's `slide_up:` and " \
                      "`slide_down:` move it the same way. A note that `swell:`s climbs a loudness at a time, held at the " \
                      "music volume as on the Advance. The card plays from one speaker, so a part between the speakers " \
                      "(`pan -0.7`), and a note fully on one side (`pan :left` or `pan :right`), plays from it as any other. " \
                      "The chip has no width of pulse, so a `duty:` that steps from shape to shape is not heard: the note " \
                      "holds its tone. The chip's highest note is about 6.2 kHz, so a slide up or a vibrato on a note near " \
                      "it stops rising there. #{Answers::NO_FM_PARTS}"),
          play_song: works,
          stop_music: works,
          hold_music: works,
          release_music: works,
          music_volume: works,
          fade_music_in: works,
          fade_music_out: works,
          songs: works(limits: [
            refused_part(:glides,
                         "this build does not glide a recorded note yet. To fix this, take out " \
                         "`glides: true`.",
                         because: :not_made)
          ]),
          sound_effects: works("see `song`."),
          sound_driver: works("#{Answers::DRIVER_RATE} " \
                              "`effects_at_once:` works. `effects_start: :on_next_tick`, `silent_music_stops_ticks: true` and a request's " \
                              "`sent_after_rows:` are refused: they set the sound driver of the Game Boy Advance, which a PC does not have."),
          sample: works("the processor mixes recordings, up to eight at a time, each with its own loudness, and the " \
                        "Sound Blaster plays the mix.", limits: [
            refused_part(:shaped_recording,
                         "this build does not play a recording with a shape yet. To fix this, take out the `envelope:`.",
                         because: :not_made)
          ]),
          instrument: works("see `sample`."),
          chip_song: works("the data's writes go to the AdLib card as their ticks come, from the data's few bytes and not a recording. The card is sent each write from the timer's interrupt, within an eighth of a frame of its tick. A game that plays a log cannot also use `beep` or songs. `play(pitch:)` and a `volume:` other than `:full` are refused, and one log can have at most about 16000 writes (logs together can have more)."),
          chip_effect: works("it plays on channel 0 of the card, over the song. The song's writes to channel 0 wait until the effect ends, and are then sent again. A second effect started while one sounds takes the channel from it.")
        })

        # The verbs whose refused part is the build's limit and not the console's: a fade of part of
        # the screen asks a console that blends (Console::Questions), and how the processor does it
        # is decided when it is made. Until then the lowering refuses it as not made yet
        # (Backends::DOS::Lowering#refuse_unmade_fades!), never in the words of hardware the console
        # lacks.
        UNMADE_VERBS = %i[fade].freeze

        # Answers#refusals, less the lines whose verb is one of UNMADE_VERBS.
        def self.refusals(nodes, console, **)
          super.reject do |refusal|
            question = Questions.question_for(refusal.node, console)
            UNMADE_VERBS.include?(question&.verb)
          end
        end

        # WHAT .claude/dsl/dos.md SAYS: every answer, in the order ANSWERS gives them, and what the
        # DOS build does not make yet — +not_yet+, the lowering's own list of the program's kinds
        # it refuses for now, by what they are part of (Kit#answers_page).
        def self.reference(not_yet: {}, parts_not_made: [])
          <<~MARKDOWN
            # DOS — what every verb does there

            A game built for DOS too (`VBlank.game "NAME", consoles: %i[gba dos]`, then `vblank build`,
            which makes a program for each console, or `--console dos` for DOS's alone) is the same game on
            another machine: a 320×200 screen (`screen_width`, `screen_height`; `variants: { dos: :mode_x }`
            is 320×240 and `variants: { dos: :vesa_640x480 }` is 640×480, not made yet), pictures the
            processor draws, colours of fifteen bits and lists of 256. A frame is one vertical retrace of
            the card: 70 a second in mode 13h, 60 in the taller modes. The build makes an MZ EXE, the file
            DOS loads and DOSBox runs.

            It is a 32-bit program for a 486. Its code, pictures, tables and songs can be as large as
            the PC's memory holds. Its recordings, save memory and the pictures on the screen
            stay in the first 640K, and a game that does not fit there is refused when it is
            built. Its tiles are held to 1 MB. Its songs can have 65,535 notes
            in all, where a song that repeats counts each of its notes twice. A game whose
            maps, backgrounds and music pass 64K, or whose tiles pass 1 MB, has the maps and tiles
            of each scene's own backgrounds read from its file as the scene starts, as a game reads
            a level: the read takes a moment, and the sound plays through it. A game still past 64K
            that way, or with one scene or none, keeps its maps with its tiles, and the 1 MB then
            counts both. With scenes read that way, the 1 MB counts what every scene shows and the
            biggest scene's own.
            A game with more code, pictures and tables than a PC of 4 MB holds has the code of each
            scene read from its file too, as the scene is called, so that it needs less of the PC's
            memory. The smallest scenes, up to 128K in all, stay in memory, so a change to a pause
            screen and back reads nothing. Two bigger scenes called in one pass read the file twice
            in every pass, so call one of them in a pass. A game that reading by scene cannot bring
            under that size, or does not make smaller, is kept whole. `rom.profile` refuses a game
            read this way: profile one scene in a smaller build (`slices.md`).
            `variants: { dos: :sixteen_bit }`
            makes a 16-bit one, for a 386, or for a machine that a memory manager or Windows already has in
            protected mode. Its code is held to 64K, and its pictures, tables, maps and music together to
            another 64K. `:mode_x`, the 320 × 240 screen, is a 32-bit program too, so a machine that needs
            the 16-bit program does not have that screen.

            `examples/everywhere.rb` is one game file built for the Advance and DOS among others: it lays
            itself out from `screen_width` and `screen_height`, and asks `built_for?(:dos)` to give DOS's
            program a second ball, to show how. Every verb has one of three answers there:

            - **works** — the same game, played the same way.
            - **partly** — the verb works, but for the parts listed under it.
            - **refused** — the build stops before anything is made, naming the hardware a PC lacks or the
              part this build does not make yet, and what to use instead.

            The Advance's answers are in `.claude/dsl/game-boy-advance.md`.

            #{answer_lines.join("\n")}

            ## Not made yet

            #{not_yet_words(not_yet)}#{parts_not_made_words(parts_not_made)}
          MARKDOWN
        end

        # THE VERBS WHOSE STEPS THE BUILD DOES NOT MAKE YET, by the part of the build they wait on —
        # the parts of Backends::DOS::Lowering::NOT_LOWERED_YET, and the other parts it refuses by
        # name (Lowering#refuse_unmade_parts!). A verb is here when a game that uses it reaches a
        # step of the part; the lowering's coverage test holds the parts to the lowering's. Each
        # part is named by what a game would see missing, and by the steps it is made of: a skip in
        # a test run, and a refusal, name the part, so it reads as the thing to make.
        PART_SEE_THROUGH = "a layer seen through another"
        PART_PULL = "how far a trigger is pulled"
        PART_RUMBLE = "rumble"
        PART_SOUND_CLOCK = "a sound driver clock that changes"
        PART_TILE_BLOCKS = "a block of tiles set at once"

        # The steps of each part (Backends::DOS::Lowering::NOT_LOWERED_YET lists the ones still not
        # lowered).
        KINDS_OF_PARTS = Ractor.make_shareable({
          PART_SEE_THROUGH => %i[see_through],
          PART_PULL => %i[pulled],
          PART_RUMBLE => %i[rumble],
          PART_SOUND_CLOCK => %i[sound_clock],
          PART_TILE_BLOCKS => %i[set_tile_block]
        })

        # The part a step is in that no part names, so a kind added later is refused and counted as
        # it is.
        PART_UNNAMED = "steps no part names yet"

        # The verbs a game can reach each part with. A verb is listed for the use that is refused,
        # and the same verb in another use may build; the DOS kind coverage test plays a game of
        # each and holds this list to the build.
        VERBS_NOT_MADE_YET = Ractor.make_shareable({
          PART_SEE_THROUGH => %i[],
          PART_PULL => %i[pulled],
          PART_RUMBLE => %i[rumble],
          PART_SOUND_CLOCK => %i[sound_driver_clock],
          PART_TILE_BLOCKS => [%i[background cell_block]]
        })

        # The parts of a verb that works which the build does not make yet, each in the words its
        # refusal counts skips by: a screen variant (Lowering#refuse_unmade_variant!), a kind of
        # sprite (Lowering::Sprites::PART).
        def self.parts_not_made_words(parts) = parts.map { |part| "\n- #{part}: a game that uses one is refused." }.join

        # What the page says of the steps the DOS build does not make yet: for each part, the
        # verbs that wait on it and the steps it names in a refusal.
        def self.not_yet_words(not_yet)
          return "The build for DOS makes every kind of step that the answers above do not refuse." if
            not_yet.empty?

          "An answer above is what DOS does with a verb. The build for it is still growing,\n" \
            "and a game that reaches one of these parts is refused, naming the part, until it is made.\n\n" +
            not_yet.map do |part, kinds|
              verbs = VERBS_NOT_MADE_YET.fetch(part, []).map { |entry| "`#{Array(entry).first}`" }.join(", ")
              reached = verbs.empty? ? "no verb of its own reaches it" : "reached with #{verbs}"
              "- #{part}: #{reached}; the steps #{kinds.map { |kind| "`#{kind}`" }.join(', ')}"
            end.join("\n")
        end
      end
    end
  end
end
