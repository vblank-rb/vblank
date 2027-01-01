# The Game Boy Color — what every verb does there

A game built for the Color too (`VBlank.game "NAME", consoles: %i[gba gbc]`, then
`vblank build`, which makes both cartridges, or `--console gbc` for the Color's alone) is
the same game on a smaller machine: a 160×144 screen (`screen_width`, `screen_height`),
eight buttons, one background, forty sprites (ten on a row of the screen), and colours in
lists of four: eight lists for the screen behind the sprites, and eight for the sprites.
Every verb has one of three answers there:

- **works** — the same game, played the same way.
- **partly** — the verb works, but for the parts listed under it.
- **refused** — the build stops before anything is made, naming the hardware the Color
  lacks and what to use instead. Nothing is shown differently: a game either plays the
  same on the Color or is refused there.

The Advance's answers are in `.claude/dsl/game-boy-advance.md`.

- `screen` — **partly**: `screen :tiled` and `screen :bitmap` work. A painted (bitmap) screen is made of tiles internally. The limit of four colours is for each 8×8 square of the screen, not for the whole screen. The screen holds eight sets of four colours, and each square uses one set, so two squares can show different colours. The build gives each square one set for each scene. If a game paints a colour at a place that it calculates as it runs, that colour can be in every square. If a scene does not clear the screen, its squares also keep the colours of the scene before it. The build refuses a game that can paint a fifth colour into a square, and names the square. It also refuses a game that needs more than eight sets, or whose colours cannot each keep one place in every set. `tear_free: true` keeps one picture, because a Game Boy Color always shows a painted picture whole. `backdrop:` works for the whole game. The Color keeps the backdrop as the first colour of each of its colour lists, so a scene that says a different backdrop is refused. A backdrop that follows a list of colours (`backdrop:` names a list) is not made yet: the build refuses it and says so. `screen :rotozoom` is refused: a Game Boy Color cannot turn or resize a background. `pixel_size: 2` is refused: a Game Boy Color cannot show a pixel bigger. `shown_rows:` is refused: a Game Boy Color cannot switch its screen off for some rows only.
  - A turning screen (`screen :rotozoom`) — **refused**: it cannot turn or resize a background. To fix this, use `screen :tiled`.
  - Bigger pixels (`pixel_size:`) — **refused**: it has no way to show a pixel bigger. To fix this, take out `pixel_size:`, or give it only to a console that has it (`built_for?`).
  - Rows given up (`shown_rows:`) — **refused**: it can switch off only the whole screen, and only between frames. To fix this, take out `shown_rows:`, or give it only to a Super Nintendo (`built_for?(:snes)`).
- `setting` — works: the same as on the Advance.
- `feature?` — works: the same as on the Advance.
- `built_for_computer?` — works: false on a cartridge.
- `console` — works: it gives this console's own numbers (see `screen.md`).
- `built_for?` — works: true when asked about :gbc.
- `screen_width` — works: 160 on a Game Boy Color.
- `screen_height` — works: 144 on a Game Boy Color.
- `border` — works: it does nothing on a Game Boy Color, which shows the game's screen whole. The same game built for the Advance with `variants: { gba: :color_screen }` shows the border round its screen.
- `wait_vblank` — works: in a game loop, the sprites and scroll of a pass show on the frame after the wait. If a game writes the wait in a scene or an `if`, they show a frame later than that.
- `halt` — works: the same as on the Advance.
- `debug_halt` — works: the game stops there, as `halt` does; the cartridge is not cut short.
- `game_loop` — works: the same as on the Advance.
- `once_a_frame` — works: the same as on the Advance.
- `hold_frame` — works: the same as on the Advance.
- `frames_since_power_on` — works: the number includes the frames that the console uses to set up the game.
- `each_pass` — works: the same as on the Advance.
- `every` — works: the same as on the Advance.
- `after` — works: the same as on the Advance.
- `repeat` — works: the same as on the Advance.
- `timer` — works: a timer ticks by the frame, as the interpreter counts it.
- `pixel` — works: the same as on the Advance.
- `fill_rect` — works: the same as on the Advance.
- `draw_rect_at` — works: the same as on the Advance.
- `draw_column_at` — works: the same as on the Advance.
- `place` — works: a place is data in the cartridge. To draw it is refused: see `draw_place`.
- `viewer` — works: a viewer is variables. To draw a place from it is refused: see `draw_place`.
- `change_picture` — works: a slot is a number in a list. To draw the place is refused: see `draw_place`.
- `shading` — works: a shading is data in the cartridge. To draw a place with it is refused: see `draw_place`.
- `sunlight` — works: the light of a place is data in the cartridge. To draw the place is refused: see `draw_place`.
- `fog` — works: the fog of a place is data in the cartridge. To draw the place is refused: see `draw_place`.
- `screen_spot` — works: the processor turns and projects the point. With no multiply instruction, each spot takes many times longer than on a Game Boy Advance.
- `draw_place` — **refused**: this build does not draw a place on a Game Boy Color yet. For a view of walls, use `draw_column_at`.
- `clear_screen` — works: the same as on the Advance.
- `inside` — works: the same as on the Advance.
- `grid` — works: the same as on the Advance.
- `camera` — works: a painted screen on a Game Boy Color is the size of the screen, so moving the view over it shows black past the picture's edge. To move over a bigger world, use a tiled background and `scroll_to`. On a tiled screen the camera moves the background and the sprites together.
- `redraw_on_change` — works: a painted screen on a Game Boy Color is always shown whole, so a picture painted only on a change never tears.
- `fade` — **partly**: `fade` and `tint` change the colours the console shows, not the picture, as on the Advance. The background and every sprite read the same colours, so a fade reaches all of them. A Game Boy Color cannot fade part of the screen, so `under:`, `inside:` and `outside:` are refused. `fade ..., by:` and `back_by:` move each of red, green and blue by the same number of its 31.
  - A fade of part of the screen (`under:`, `inside:`, `outside:`) — **refused**: the whole picture reads the same lists of colors, so `under:`, `inside:` and `outside:` are refused. To fix this, fade the whole screen.
- `tint` — works: the same as on the Advance.
- `fade_in` — works: the same as on the Advance.
- `fade_out` — works: the same as on the Advance.
- `flash_screen` — works: the same as on the Advance.
- `fade_level` — works: the same as on the Advance.
- `shake_screen` — works: the same as on the Advance.
- `pixelate` — **refused**: this build does not show the screen in blocks on a Game Boy Color yet. Use `fade_out` and `fade_in` to go from one screen to the next.
- `pixelate_in` — **refused**: see `pixelate`.
- `pixelate_out` — **refused**: see `pixelate`.
- `pixelate_size` — works: the same as on the Advance.
- `spotlight` — **refused**: this build does not darken the screen outside a light yet. Use `fade` to darken the whole screen.
- `iris_in` — **refused**: the iris is the game's light closing, and this build does not make a light yet. Use `fade_out` and `fade_in`.
- `iris_out` — **refused**: see `iris_in`.
- `iris_shut?` — **refused**: see `iris_in`.
- `pulse` — **refused**: a Game Boy Color cannot resize a sprite. Draw the sprite's sizes as poses and `face` them in turn.
- `camera_follows` — works: the same as on the Advance.
- `image` — **partly**: a sprite's picture holds three colours and see-through. A background tile that gives its pixels as places in a list of four colours, and has no see-through pixel, holds all four. Every tile from one list uses the same colours, so the screen holds eight such lists. Any other background tile holds three colours and the backdrop, which is black. The build refuses a picture with more, and names its colours.
  - A sprite's picture of sixteen or more colors — **refused**: a sprite's picture holds 3 colours and see-through.
  - A background tile of sixteen or more colors — **refused**: a background tile holds 3 and the backdrop, or the 4 colours of a list of its own.
  - A pose with pieces of several banks of colors (`frame:` of a data pack) — **refused**: this build does not make a pose whose pieces are drawn from several banks of colors yet.
- `color` — works: the same as on the Advance.
- `rgb` — works: the same as on the Advance.
- `rgb8` — works: the same as on the Advance.
- `colors` — **partly**: a list of colours holds four places on a Game Boy Color, the first see-through on a sprite. The console holds eight lists for sprites. A game can use more: each list borrows one of the eight when a sprite that wears it is drawn. More than eight lists on the screen at once do not fit, and a sprite that finds no free list shows another list's colours. A profile of the game says how many times a sprite showed another list's colours. Sprites that show the same colours share one of the eight. In a game with more than 254 lists of colours, the same colours can use two of the eight. If the profile shows that a sprite showed wrong colours, show sprites with fewer different colours on the screen at the same time.
  - A list of more than four places — **refused**: a list of colours holds four places on a Game Boy Color, so a sprite's picture holds 3 colours and see-through from one list.
- `recolor` — works: the same as on the Advance.
- `color_walk` — works: the same as on the Advance.
- `colors_name_of` — works: the same as on the Advance.
- `colors_in_use` — works: a set can name eight lists or fewer, because the console holds eight lists for sprites. A set with more is refused, naming the set.
- `mirror` — works: the same as on the Advance.
- `upside_down` — works: the same as on the Advance.
- `blit` — works: on a painted screen, its colours count towards the four colours of each square that it covers.
- `sprite` — **partly**: a sprite is made of the console's 8×8 pieces, forty at once and ten on any one row of the screen. If there are more, the pieces furthest back are not shown: past forty, on the whole screen; past ten, on that row. A sprite whose poses are drawn from different lists of colors shows each pose in the colors of its own list. It can draw all those lists with one other list (`draw_with({ hero: :white, cape: :white })`). If the game says `sprite_piece_size: { gbc: [8, 16] }` where it is named, every piece is 8×16: two 8×8 squares one above the other are one of the forty, and a square with none under it is one too, with an empty lower half. The console holds 256 tiles of sprite pictures at once. When a game needs more, the pictures that only one scene's sprites show come in as that scene takes over. The display is off while they come in, and the scene takes over on the same frame as when every picture fits. A scene that needs more than 256 tiles, with the pictures that every scene shows, is refused. A sprite with `over_picture: true` is shown over a painted screen, as on the Advance. The sprites are then copied to the console in each blank. So less of each blank is left to copy the painted screen's tiles.
  - Turning or resizing (`scale`, `face_angle`, `turn`) — **refused**: a Game Boy Color cannot turn or resize a sprite. To fix this, draw the turns as poses.
  - In front of a background's cells (`in_front: true`) — **refused**: a Game Boy Color draws a background cell marked in front over every sprite. To fix this, take away `in_front: true`.
  - Following the list of each pose (`draw_with({ hero: :hero })`) — **refused**: this build does not make a sprite whose pictures have different `colors:` lists follow them yet.
- `draw_in_order` — works: the same as on the Advance.
- `hide_sprites` — works: on the next frame, no sprite shows. On the frame after, every sprite shows where it is.
- `picture_groups` — works: the Color copies a group's pictures into its sprite memory when the group comes up, as the Advance does. The Color holds 256 tiles of sprite pictures. A frame copies 32 tiles. If a group has more, the copy takes more frames, and no sprite shows until the copy ends.
- `pool` — works: its sprites count towards the forty.
- `box` — works: the same as on the Advance.
- `tiles` — works: tiles of four colours each.
- `background` — **partly**: one background at a time, scrolled and changed as on the Advance, and bent row by row with `scroll_each_row`. With `first_color_solid: true`, a background from the data pack shows each bank's first colour where a tile has place 0, as the console's own background palette does, in place of the backdrop. `image ..., places:, colors: :list` takes it too, for a picture that a background or a status bar draws. Only cells of 8×8 pixels from tiles of four colours or fewer have it. Its tiles can take turns through pictures (`tile_pictures`). Also, `color_walk` keeps a list's first colour, so a fade of such a background is given lists of its own. Built as C, JavaScript or Ruby it is not made yet with a sprite behind the background or with `cells_in_front: true`. With `cells_in_front: true`, each cell that the map marks is in front of every sprite, as the console draws a cell with its priority bit set. A `background` line that runs while a painted screen is up shows nothing over that screen, even in a pass that then leaves it. So the build warns about such a line. `above_row:` is refused: this build does not make it yet. `hide` and `show` are refused: this build does not make them yet. `show_only_inside` is refused: a Game Boy Color cannot hide its background outside a box. Its one window is a layer that covers the background from a corner to the bottom right of the screen. The console holds 32×32 cells of a map at once, so a bigger map is brought into view as the view moves. On a bigger map, `scroll_each_row` is right for a row offset from -8 to 8 pixels. Hold the offset there with `clamp`. An offset of more than 8 can show wrong cells at the right side of the screen. An offset of less than -8 can show them at the left side. To bend a row further, use a map of 32×32 cells or less. If the view stays at x = 0, you can also use a map of 21 cells or less across. A second background showing at once is refused, and so are `rotate` and `scale`: a Game Boy Color cannot turn or resize a background. The console holds 512 different background tiles at once. When a game needs more, each scene's own tiles come in as the scene takes over, and each area's tiles of a background that walks between areas come in as a map of the area is shown. The display is off for that one frame. A scene or an area that needs more than 512 tiles is refused. The console holds eight lists of colours for backgrounds at once. When a game needs more, the lists of each scene and each area come in with its tiles. A fade or a tint that is on then changes them too. A scene or an area that needs more than eight lists, with the lists that every scene shares, is refused. A background that walks between areas can be told `draw_with` when the console holds the lists of every area at once. If the game uses more lists than the console holds at once, each area brings its own lists in. Then `draw_with` on a background that walks between areas is refused. `held: true` changes nothing: a Game Boy Color already keeps the cells a pass changes with `set_tile` and writes them in the gap between frames. A pass keeps 160 cells, and the gap has time for about 60 of them. The others show as the display allows on the next frame.
  - A background with more than one list the game changes — **refused**: this build does not make a background that draws with several lists of colors that the game changes yet.
  - A background that turns or resizes — **refused**: it cannot turn or resize a background. To fix this, take away `rotate!` and `scale`, or draw each size or turn as a picture of its own.
- `status_bar` — works: the bar is a layer of its own beside the one background, so a game with a bar still has its background. The bar's tiles and the background's tiles share the room for 512 tiles. A game with a bar cannot have a `screen :bitmap`, because the bar and a painted screen use the same memory. And a sprite cannot be behind a background in it: on a Game Boy Color, a sprite behind a background is behind the bar too.
- `canvas` — works: its colours are four, as a background's tiles' are.
- `tile_pictures` — works: its colours are four, and each picture of 8×8 goes through a list, so a change costs what `changed` costs.
- `sprite_tiles` — works: a set holds at most 128 tiles, of four colours with see-through. A load is copied from the cartridge in the blank after the pass. A pass can load 8 times, as on every build. If the game draws sprites in pieces of 8×16, each piece of a pose is an even tile of the set with the next tile under it.
- `layers` — **partly**: a layer holds a background or sprites; a background in front of a sprite works. `transparency:`, `shows:`, `shows_behind:` and `subtract: true` are refused: a Game Boy Color cannot show one layer through another.
  - One layer seen through another (`transparency:`) — **refused**: it cannot show one layer through another. To fix this, take out `transparency:`, `shows:`, `shows_behind:` and `subtract: true`.
- `layer` — works: see `layers`.
- `draw_text` — works: painted on a painted screen; on a tiled one each letter is a sprite, so they count towards the forty, ten to a row.
- `draw_number` — works: see `draw_text`.
- `font` — works: a font of the game's own pictures (`pictures:` or `strip:`) draws each character as its picture: a `blit` on a painted screen, a sprite on a tiled one. So on a tiled screen each picture holds 3 colours and see-through, as any sprite does.
- `text_width` — works: the same as on the Advance.
- `text_height` — works: the same as on the Advance.
- `menu` — works: see `draw_text` for what its rows are made of.
- `save_var` — works: kept in the cartridge's battery-backed memory.
- `save_data` — works: kept in the cartridge's battery-backed memory.
- `save_list` — works: see `save_data`.
- `part` — works: the same as on the Advance.
- `start_over` — works: the same as on the Advance.
- `clock` — works: read from a clock chip in the cartridge, as Pokémon Gold, Silver and Crystal had. This chip counts days and keeps no date. So `clock.set?` is false and every reading is 0 until the game sets the clock with `clock.set_to`, from a screen of its own that asks the player. After that, the time moves on with the chip, and the save keeps it.
- `saves_keep_everything` — works: the same as on the Advance.
- `list` — works: the same as on the Advance.
- `func` — works: `fast:` means nothing on a Game Boy Color, which runs all of its code alike.
- `call` — works: the same as on the Advance.
- `scene` — works: see `func` for `fast:`.
- `uses` — works: a pack's verbs are verbs of the game's own, and each one has its answer here.
- `data_pack` — works: the cartridge holds what each slot holds, as if the game had written it.
- `table_groups` — works: the cartridge holds every table in reach the whole time, so `load` reads nothing and costs nothing.
- `shell_screen` — works: the cartridge holds nothing of it. Only a build as a shell shows a first screen.
- `dump_func` — works: it lists the SM83 code a routine was made into, with the game's variables and the runtime's routines by name.
- `entry` — **refused**: `entry` is raw ARM for the Advance's processor, which a Game Boy Color does not have.
- `held` — works: the eight buttons a Game Boy Color has. `:l` and `:r` are refused: it has no shoulder buttons. `:x` and `:y` are refused too: it has no X or Y button. `player: 2` or more is refused, and `players:` more than 1 is refused too: it has one controller. `player: :any` reads that one controller.
- `pressed` — works: see `held`.
- `pulled` — works: 0 or 100. Each button of a Game Boy Color is on or off, so a button reads 100 while it is held and 0 when it is not. The build refuses a button it does not have, as `held` does.
- `max_players` — works: the same as on the Advance.
- `drawing_for_local_player` — works: the player is always 1: a cartridge is played by one person.
- `mark` — works: the mark is one more of the console's sprites, shown over the sprite it marks.
- `players_connected` — works: always 1: a Game Boy Color has one controller.
- `rumble` — works: the cartridge carries a rumble motor, and the motor runs on the frames the pattern says. A cartridge with a `clock` has no motor, so a game that uses both is refused.
- `computer_keys` — works: they are for the game built for a computer (the window, `vblank run`, the web page): the cartridge is built byte for byte as without it.
- `computer_gamepad` — works: they are for the game built for a computer (the window, `vblank run`, the web page): the cartridge is built byte for byte as without it.
- `seed` — works: the same as on the Advance.
- `randomize` — works: the same as on the Advance.
- `roll` — works: the same as on the Advance.
- `rand` — works: the same as on the Advance.
- `chance` — works: the same as on the Advance.
- `random_numbers` — works: the same as on the Advance.
- `sound:` — works: `main_volume:` sets the main volume of the sound chip to the nearest of its eight steps, from an eighth to all. At 0, the sound stays off.
- `define_sound` — works: the same as on the Advance.
- `beep` — works: the same as on the Advance.
- `noise` — works: the same as on the Advance.
- `wave` — works: the same as on the Advance.
- `stop_wave` — works: the same as on the Advance.
- `song` — works: on the square, wave and noise voices. A part played on a recording (`voice ..., plays:`) is refused. A Game Boy Color plays one recording at a time, and the game's own recordings use it (see `sample`). A square, wave or noise part between the speakers (`pan -0.7`) plays from one speaker if that side is two or more times as loud as the other side. If not, it plays from both speakers. A part that plays an FM instrument (`plays:` an `FMInstrument`) is refused: the console has no FM chip to load it into.
- `play_song` — works: the same as on the Advance.
- `stop_music` — works: the same as on the Advance.
- `hold_music` — works: the same as on the Advance.
- `release_music` — works: the same as on the Advance.
- `music_volume` — works: the same as on the Advance.
- `fade_music_in` — works: the same as on the Advance.
- `fade_music_out` — works: the same as on the Advance.
- `sound_driver` — works: A rate it names says how often the driver wakes, not how sound effects count (`sound.md`). A driver at the screen's own rate (`interrupts_per_second: 4_194_304 / 70_224r`) is woken by the vertical blank and takes no timer, at any tempo, with its habits, `sent_after_rows:` and `now:`. One that names `first_wake_at:` or changes its clock takes the timer. `effects_start: :on_next_tick`, `silent_music_stops_ticks: true`, `effects_at_once:`, a request's `sent_after_rows:` and its `now: true` work. A `now: true` song or effect is stamped with the screen line the call is on, and the first wake after that line takes it up. A timer in a game with recorded sound and `scroll_each_row` is refused: this build does not make that yet. A loop of a written count that asks for more than 128 sound effects in one pass is refused: the driver keeps 128 until it wakes.
- `sound_driver_clock` — **partly**: the clock changes between the frame's pace and the timer.
  - A sound driver clock that changes in a game with recorded sound (`play_sample`) — **refused**: this build does not make a clock that changes and recorded sound (`play_sample`) at the same time yet: the recording's samples have the one timer. To fix this, take out `sound_driver_clock` or `play_sample`.
- `songs` — **partly**: a part played on a recording is refused, as `song` says, so a recorded note with `glides: true` is refused too. A note on the noise voice can have its own `metallic:`, and a note on the wave voice can have its own `wave:`. The note sets them when it starts.
  - A recorded note that glides (`glides: true`) — **refused**: this build does not play a recording as a part of a song yet. To fix this, take out `glides: true`.
- `sound_effects` — works: see `song` for recordings, so `cuts_own_notes: true` and `note_fade_out:` change nothing. A game can have as many effects as the cartridge's banks hold. If the effects do not fit in the part of the cartridge always in view, the build keeps them in the banks.
- `sample` — **partly**: it plays one recording at a time, on the wave voice. Each sample turns the voice full on or off, so the sound is rough, as a Color game's voice clips are. A play while a recording sounds is not heard. To start a recording again while it sounds, stop it first: `boom.stop`, then `boom.play`. A recording can loop and play at another note (`pitch:`). The wave voice has no three quarters, so a recording at three quarters of its volume plays at full. A recording with a shape (`envelope:`) is refused. The wave voice is the recording's while it plays: a `wave` or `stop_wave` said then takes effect as the recording ends, a wave the game was sounding comes back then, and so does a wave note a song is holding. A sound effect's wave part is not heard while a recording plays, and its next note after the recording sounds.
  - A recording with a shape (`envelope:`) — **refused**: it plays one recording at a time on its wave voice, full on or off, so a recording has no shape. To fix this, take out the `envelope:`.
- `instrument` — **refused**: this build does not play a recording as a part of a song on a Game Boy Color yet: a song's parts play on its square, wave and noise voices (see `song`). Write the part for the square or wave voice. An instrument made with `fm:` works when the game plays it with `play`.
- `chip_song` — works: it plays as the recording the log's writes make (see `sample`), since the console has no AdLib card.
- `chip_effect` — works: see `chip_song`.

## Not made yet

The build for the Color makes every kind of step that the answers above do not refuse. Some
uses of a step are not made yet, such as a background of tiles smaller than 8×8.
A game that reaches one is refused with words that name it.
