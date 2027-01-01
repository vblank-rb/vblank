# The PlayStation — what every verb does there

A game built for the PlayStation too (`VBlank.game "NAME", consoles: %i[gba ps1]`, then
`vblank build`, which makes a program for each console, or `--console ps1` for the
PlayStation's alone) is the same game on another machine: a 320×240 screen (`screen_width`,
`screen_height`), pictures drawn by its graphics chip, colours of fifteen bits and lists of
256. The build makes a PS-X EXE, the file an emulator or a loader on a real console runs.

## What a PlayStation game looks like

A game for the PlayStation alone is a 3D scene seen by a camera, unless its author asks for a
flat one. A game for other consoles too has one look on all of them, unless its author asks for
3D, or for each console to look its best. "Isometric" and "seen at an angle" do not ask for 3D.

Give a 3D scene the console's own look:

- Few faces and corners that show: a round thing of 8 to 12 `sides:`, a board of flat squares.
- Plain colors or small pictures (16, 32 or 64 pixels a side), lit from above.
- Corners that move by a pixel as the camera moves. The console draws them that way, so leave them.
- Pictures that bend a little on a face that leans away.

### What a scene is made of

- `screen :bitmap, tear_free: true` is a picture of 320 × 240. On each pass: `clear_screen`, then
  the places, then the text.
- `place` holds shapes: `box`, `disc` and `ball`, or `point` and `face` for a shape of your own.
  Each takes a `color:` or a `picture:` (an `image`; a `ball` takes a color only). `box`, `disc`
  and `ball` come lit. For light that changes across a face, give the place a `shading`.
- `viewer` is the camera. `orbit` circles a spot, `glide_to` moves to another view and `look_at`
  turns to a thing that moves.
- `draw_place :name, seen_by: eye` draws a place. Make each thing that moves (a piece, a cursor
  square) a place of its own, and draw each copy of it with `at:` and `facing:`.
- `draw_text` and `draw_number` after the places are on top of the scene. `screen_spot` gives the
  pixel where a point of the scene shows, for a mark or a label.
- Trees, people and signs are flat squares with see-through pictures, each a place drawn with
  `facing: eye.upright_facing`. Drawn one after another, they go farthest first on their own.
- A sky is painted before the places: bands of `fill_rect` for a blend, and far hills as a
  picture slid by `eye.heading`.
- `places.md` tells each of these in full.

### Rules of the drawing

- Shapes drawn with `at:` or `facing:`, one after another, are drawn farthest first. Thus you can
  write them in any order. A place drawn without `at:` and `facing:` is drawn where you write it,
  and it covers what was drawn before. So write a board or a floor first.
- A place with pictures or a shading is drawn in perspective unless the call says otherwise. That
  keeps its pictures and light in place, and costs many times more on a face that is large on screen.
  So cut a big floor or wall into faces of 64 pixels or less on screen, and write `perspective: :none`
  on its `draw_place`: cheap, and it looks almost the same. Name no perspective for a larger face
  whose picture or light changes across it, or for a face that itself goes from dark to full light.
  A place of plain colors with no shading is drawn with `:none` already.
- In a spot picked between two Arrays (`turn == 0 ? red_view : white_view`), write every number as
  a fraction: `0.0`, not `0`.
- For clean edges, make a picture 64 pixels or less each way, and lay it once on a face. A larger
  picture, a repeated one, and one in a place that `change_picture` changes can show dots of their
  first row or column along the far edges of a face.

### A complete example

A board, sixteen pieces, a camera that swings from side to side and a line of text:

```ruby
Board = VBlank.game "BOARD", consoles: %i[ps1] do
  screen :bitmap, tear_free: true

  place :board do
    box size: [8, 0.4, 8], at: [0, -0.2, 0], color: :orange # its top is at height 0
    8.times do |row|
      8.times do |column|
        next if (row + column).even?

        left = column - 4
        near = row - 4
        face point(left, 0, near + 1), point(left + 1, 0, near + 1),
             point(left + 1, 0, near), point(left, 0, near), color: :gray
      end
    end
  end
  place(:red) { disc radius: 0.4, height: 0.2, sides: 10, color: :red }
  place(:white) { disc radius: 0.4, height: 0.2, sides: 10, color: :white }

  eye = viewer :eye, at: [-4, 6, -6]
  eye.look_at [0, 0, 0]
  to_right = true

  game_loop do
    if to_right
      eye.glide_to [4, 6, -6], looking_at: [0, 0, 0], frames: 180
    else
      eye.glide_to [-4, 6, -6], looking_at: [0, 0, 0], frames: 180
    end
    to_right = !to_right unless eye.gliding?

    clear_screen :black
    draw_place :board, seen_by: eye
    # The pieces are drawn farthest first, in any order the game writes them.
    4.times do |k|
      left = (2 * k) - 3.5
      draw_place :white, at: [left, 0, 3.5], seen_by: eye
      draw_place :white, at: [left + 1, 0, 2.5], seen_by: eye
      draw_place :red, at: [left, 0, -2.5], seen_by: eye
      draw_place :red, at: [left + 1, 0, -3.5], seen_by: eye
    end
    draw_text "RED TO PLAY", :center, 8, :white
  end
end
```

### What a scene affords

A pass of the game loop that fits in one frame gives 60 pictures a second, and one that takes two
gives 30. Plan with these, counting the faces turned to the camera (a closed shape shows about
half of its faces):

| in one pass | 60 a second | 30 a second |
|---|---|---|
| straight faces, about 15 pixels across | 500 | 1000 |
| straight faces, about 45 pixels across | 180 | 400 |
| faces in perspective, about 15 pixels across | 450 | 900 |
| faces in perspective, about 45 pixels across | 40 | 100 |
| faces in fog, about 15 pixels across | 500 | 1000 |
| faces in fog, about 45 pixels across | 180 | 400 |
| `draw_place` calls with `at:`, each of a small `box` | 50 | 100 |
| the same calls with `sorted: false` | 80 | 180 |
| `draw_place` calls with `at:` and `facing:`, of the same `box` | 35 | 70 |
| `draw_place` calls with `at:`, each of a small `box` that a shading lights | 45 | 90 |
| the same calls with `facing:`, all turned one way | 30 | 60 |

A straight face is a plain color in a place with no shading, or any face drawn with
`perspective: :none`. A face in perspective has a picture or a shading and is drawn without that.
Each row is a scene of one kind alone: a scene of two kinds shares the frame between them. A board
of 64 squares, 24 discs of 12 sides and a moving camera take under half a frame. When the 24 discs
turn one way, the same scene takes under two thirds of a frame.

A shape that `facing:` turns gets new light only when it faces a different way than the last shape
drawn of its place. Under a shading, boxes that each turn their own way take about twice the time
that they take with `lit: false`. With no shading, they take about a fifth more. To spend less time
on this, give the line `lit: false`. Then the light turns with the shape, and in a place with a
shading there is no light. `vblank profile` tells what a game takes.

## What every verb does

Every verb has one of three answers on a PlayStation:

- **works** — the same game, played the same way.
- **partly** — the verb works, but for the parts listed under it.
- **refused** — the build stops before anything is made, naming the hardware the PlayStation
  lacks or the part this build does not make yet, and what to use instead.

The Advance's answers are in `.claude/dsl/game-boy-advance.md`.

- `screen` — **partly**: `screen :bitmap` and `screen :tiled` work: the graphics chip draws both into video RAM. The game's screen is the PlayStation's whole picture, 320 × 240, so a game laid out from `screen_width` and `screen_height` fills it, and a painted picture has a colour of fifteen bits in each pixel, the same colours as on the Advance. `tear_free: true` keeps two pictures, one drawn while the other shows. The build does not make `screen :rotozoom` yet: it refuses it and says so. `pixel_size: 2` is refused: the build does not show a painted screen bigger yet. `shown_rows:` is refused: a PlayStation can write its video memory at any time, so rows that do not show give it no more time.
  - Bigger pixels (`pixel_size:`) — **refused**: this build does not show a painted screen bigger yet. To fix this, take out `pixel_size:`, or give it only to a console that has it (`built_for?`).
  - Rows given up (`shown_rows:`) — **refused**: it can write its video memory at any time, so rows that do not show give it no more time. To fix this, take out `shown_rows:`, or give it only to a Super Nintendo (`built_for?(:snes)`).
- `setting` — works: the same as on the Advance.
- `feature?` — works: the same as on the Advance.
- `built_for_computer?` — works: false on a PlayStation.
- `console` — works: it gives this console's own numbers (see `screen.md`).
- `built_for?` — works: true when asked about :ps1.
- `screen_width` — works: 320 on a PlayStation.
- `screen_height` — works: 240 on a PlayStation.
- `border` — works: it does nothing on a PlayStation, which shows the game's screen whole.
- `wait_vblank` — works: in a game loop, the sprites and scroll of a pass show on the frame after the wait. If a game writes the wait in a scene or an `if`, they show a frame later than that.
- `halt` — works: the same as on the Advance.
- `debug_halt` — works: the game stops there, as `halt` does; the program is not cut short.
- `game_loop` — works: the same as on the Advance.
- `once_a_frame` — works: the same as on the Advance.
- `hold_frame` — works: the same as on the Advance.
- `frames_since_power_on` — works: the same as on the Advance.
- `each_pass` — works: the same as on the Advance.
- `every` — works: the same as on the Advance.
- `after` — works: the same as on the Advance.
- `repeat` — works: the same as on the Advance.
- `timer` — works: a timer ticks by the frame, as the interpreter counts it.
- `pixel` — works: the same as on the Advance.
- `fill_rect` — works: the same as on the Advance.
- `draw_rect_at` — works: the same as on the Advance.
- `draw_column_at` — works: the graphics chip stretches the column, so which row of the picture a screen row shows can be a row apart from the other builds'.
- `place` — works: a place is data in the program.
- `viewer` — works: a viewer is variables.
- `change_picture` — works: every picture the place lists is in video memory from the start, so a change copies nothing.
- `shading` — works: a shading is data in the program.
- `sunlight` — works: the build works out the colours of each lit side, so a colour of the light costs nothing as the game runs.
- `fog` — **partly**: the maths chip mixes each corner's colour toward the fog's, and the graphics chip blends the corners across the face. To make a long floor fade smoothly, make it of shorter faces. A line with fog draws about as fast as a line with `fog: false`. A line that `rom.profile` lists as slower takes much more time with fog.
  - A face with a picture that fades into fog — **refused**: this build does not fade a face that shows a picture into fog yet. To fix this, give that `draw_place` line `fog: false`, or give its faces colors.
- `screen_spot` — works: the processor turns and projects the point, as the drawing of a place does.
- `draw_place` — works: it draws as on the other consoles. The PlayStation's maths chip turns and projects the corners for a line that it can take, and the processor does this for the other lines. `rom.profile` lists the slower lines and tells you why. The graphics chip fills each face, by its own rules. Thus some pixels of a face's picture are one pixel or one picture pixel away from where the other consoles put them. In perspective, the processor cuts a face into rectangles, and the picture is exact at the corners of each rectangle. The rectangles are small where the face is near and at a slant. They are narrow in the direction where the distance changes. Thus the picture of a face is approximately three pixels or less from its exact place, lit or not. With `perspective: :every_pixel` it is approximately two pixels or less. The faces are then cut into more rectangles, and a place seen close takes approximately 30% more of the processor's time. If one `draw_place` line of a place asks for `:every_pixel`, all the lines of that place are cut so. If a face of a `perspective: :none` line meets a face in perspective, single pixels of the background can show along their edge. On a line that `rom.profile` lists as slower, the picture can be approximately four pixels from its exact place (two pixels for `:every_pixel`). In perspective, such a line can also show single pixels of the background along an edge that two faces share. A picture of 64 pixels or less each way does not show its first row or column past the far edges of a face, if no face repeats it and `change_picture` changes no picture of its place. Other pictures can show dots there. So can the pictures of a place whose faces come from a data pack, and of a game with too little memory to keep a copy of their edges. The picture of a near wall stays on the wall as the view turns. A face that is far away or seen straight on is cut into few rectangles or none. The graphics chip lights a face, as the console's own games did: it makes each picture pixel darker by the light, which changes smoothly across the face. Where the light on a small part of a face changes by less than the screen can show, that part is drawn in one shade, which is faster. If the shading makes each colour darker evenly, a pixel is mostly one level or less from the shading's colour. If the shading changes colours in another way, the pixel is the picture's colour made darker. With `perspective: :none`, the light of a large face that leans can be many levels off. Cut such a face into faces of 64 pixels or less on screen. The graphics chip mixes a see-through face (`transparency:`, `shows:`) with what is drawn under it, by three amounts only: `transparency: 50`, `shows: 100, shows_behind: 100` and `shows: 25, shows_behind: 100`. The build refuses other amounts.
- `clear_screen` — works: the same as on the Advance.
- `inside` — works: the same as on the Advance.
- `grid` — works: the same as on the Advance.
- `camera` — works: on a screen drawn from tiles, the camera moves every background and every sprite. A painted (bitmap) screen is the size of the screen, so moving the view over it shows black past the picture's edge. Sprites over the picture (`over_picture: true`) stay where they are.
- `redraw_on_change` — works: the same as on the Advance.
- `fade` — **partly**: `fade` and `tint` change the colours the console shows. On a screen drawn from tiles every list of colours the graphics chip reads is worked out again, once, on a pass that changes them. A painted screen that fades is drawn with a number for each colour, 256 colours at most. At the end of each pass, the graphics chip copies it onto the screen through a list of those colours. When the fade changes, the game changes that list. How the chip fades part of the screen (`inside:`, `outside:`, `under:`) is decided when that is made: until then the build refuses it and says so. `fade ..., by:` and `back_by:` move each of red, green and blue by the same number of its 31, in the same lists of colours.
  - A fade of part of the screen (`under:`, `inside:`, `outside:`) — **refused**: this build does not fade part of the screen yet. To fix this, fade the whole screen: take out `under:`, `inside:` and `outside:`.
- `tint` — works: the same as on the Advance.
- `fade_in` — works: the same as on the Advance.
- `fade_out` — works: the same as on the Advance.
- `flash_screen` — works: the same as on the Advance.
- `fade_level` — works: the same as on the Advance.
- `shake_screen` — works: see `camera`.
- `pixelate` — works: on a painted screen, the picture stays as the game painted it. As the screen is shown, the graphics chip copies it in blocks, because the chip has no mosaic. Sprites over the picture (`over_picture: true`) are not in blocks. On a screen drawn from tiles, this build does not make `pixelate` yet, and refuses it.
- `pixelate_in` — works: see `pixelate`.
- `pixelate_out` — works: see `pixelate`.
- `pixelate_size` — works: the same as on the Advance.
- `spotlight` — **refused**: this build does not make a light yet. To fix this, use `fade` to darken the whole screen, or leave `:ps1` out of `consoles:`.
- `iris_in` — **refused**: the iris is the game's light closing, and this build does not make a light yet. Use `fade_out` and `fade_in`.
- `iris_out` — **refused**: see `iris_in`.
- `iris_shut?` — **refused**: see `iris_in`.
- `pulse` — **refused**: this build does not make a sprite that turns or resizes yet. To fix this, draw the sprite's sizes as poses and `face` them in turn.
- `camera_follows` — works: see `camera`.
- `image` — **partly**: a picture is kept in video RAM. A picture of 16 colours or fewer takes 4 bits a pixel, and one of 256 or fewer takes 8, each pixel a number into a list of its colours. Pictures share a list where their colours fit in one. A picture of more colours takes 16 bits a pixel. A game whose pictures do not fit in video RAM beside the screen is refused when it is built.
  - A picture the game paints (`from:` an Array) — **refused**: this build does not make a game that paints a picture from a list yet.
  - A pose with pieces of several banks of colors (`frame:` of a data pack) — **refused**: this build does not make a pose whose pieces are drawn from several banks of colors yet.
- `color` — works: a colour has fifteen bits, as on the Advance.
- `rgb` — works: see `color`.
- `rgb8` — works: see `color`.
- `colors` — works: a list of colours holds 256 places on a PlayStation, the first see-through.
- `recolor` — **partly**: on a screen drawn from tiles, the list's colours are written into the lists of colours the graphics chip reads, so everything drawn with it changes on the same pass. On a painted screen, a list changes the sprites that draw with it. The build makes sprites over a painted screen (`over_picture: true`) drawn with another list.
  - A list that changes on a painted screen — **refused**: this build does not make a game that changes a list of colours on a painted screen yet.
- `color_walk` — works: the same as on the Advance.
- `colors_in_use` — works: the same as on the Advance.
- `colors_name_of` — works: the same as on the Advance.
- `mirror` — works: the same as on the Advance.
- `upside_down` — works: the same as on the Advance.
- `blit` — works: the same as on the Advance.
- `sprite` — **partly**: a sprite is a picture the graphics chip draws each frame, any size up to 256 × 256. There is no limit of sprites on a row of the screen. A sprite whose poses are drawn from different lists of colors shows each pose in the colors of its own list. It can follow those lists (`draw_with({ hero: :hero })`), or draw them all with one other list (`draw_with({ hero: :white, cape: :white })`). On a painted screen, a sprite with `over_picture: true` is drawn over a copy of the picture as it goes to the screen, so the picture stays as the game painted it. A sprite without it is painted into the picture, and what it covers is put back as it moves.
  - Turning or resizing (`scale`, `face_angle`, `turn`) — **refused**: this build does not make a sprite that turns or resizes yet. To fix this, draw the turns as poses.
- `draw_in_order` — works: the same as on the Advance.
- `hide_sprites` — works: the same as on the Advance.
- `picture_groups` — **refused**: this build does not make groups of pictures yet. To fix this, build the game for the Game Boy Advance alone for now (`consoles: %i[gba]`).
- `pool` — works: the same as on the Advance.
- `box` — works: the same as on the Advance.
- `tiles` — **partly**: the same as on the Advance.
  - A picture the game paints (`from:` an Array) — **refused**: this build does not make a game that paints a picture from a list yet. To fix this, make each picture with `image`.
- `background` — **partly**: with `first_color_solid: true`, a tile's place 0 shows the first colour of its list, as on the Game Boy Color. A sprite behind such a background is refused: this build does not make it yet, nor `cells_in_front: true` on it where a sprite is in the game or another background is in front. a background is a picture kept in video RAM, drawn by the graphics chip at its scroll. Each pixel is a number into a list of the background's colours, 4 bits a pixel for 15 colours or fewer and 8 for 255 or fewer, so `draw_with` and a fade change one list. A background of more colours takes 16 bits a pixel, and its colours cannot change. With `cells_in_front: true`, each cell that the map marks is in front of every sprite: the graphics chip draws those cells again after the sprites. A sprite told `in_front: true` is drawn again after them, so it is in front of those cells too. A map can be bigger than 64 tiles across or down, up to 8192 each way, or a background can have maps of different sizes. The map stays in the program, and the tiles are copied into video memory as they come into view. A map that `set_tile` changes is also kept in memory, 2 bytes a tile: a map of 300 by 200 tiles takes about 117K. If the tiles of all the backgrounds do not fit in video memory together, each scene's own tiles are copied in as that scene starts. The build does not make these yet: `held: true`, `hide`, `show`, `show_only_inside`, `scroll_each_row`, `above_row:`, tiles of 16 by 16, and a background that turns or resizes. It refuses each of them and says so. On a painted screen, a background is painted into the picture where it is put up. The build does not make one there that moves or changes yet. A game can show a painted screen and one drawn from tiles at different times; the build does not make a fade or a tint in such a game yet. It refuses each of these and says so.
  - A sprite behind a background that shows its first colour — **refused**: this build does not draw a sprite behind a background that shows its first colour yet.
  - Cells in front on a background that shows its first colour — **refused**: this build does not draw a background with both `first_color_solid: true` and `cells_in_front: true` yet, where a sprite is in the game or another background is in front of it.
  - A background that turns or resizes — **refused**: this build does not turn or resize a background yet. To fix this, take away `rotate!` and `scale`, or draw each size or turn as a picture of its own.
  - Tiles that take turns on a background that shows its first colour — **refused**: this build does not make tiles that take turns yet. A game that paints a picture from a list is refused.
- `status_bar` — works: the same as on the Advance.
- `canvas` — **refused**: a canvas paints a picture from a list, and this build does not make that yet. To fix this, draw the picture with sprites and backgrounds, or leave `:ps1` out of `consoles:`.
- `tile_pictures` — **refused**: a tile that takes turns paints a picture from a list, and this build does not make that yet. To fix this, draw each picture with `image`, or leave `:ps1` out of `consoles:`.
- `sprite_tiles` — **refused**: this build does not make it yet. The console can draw poses from tiles the game loads. To fix this, build the game for the Game Boy Advance alone for now (`consoles: %i[gba]`).
- `layers` — **partly**: a layer holds a background or sprites. A layer of backgrounds can be see-through by three amounts only. They are the amounts the graphics chip can mix. The first is half of the layer over half of what is behind it: `transparency:` from 50 to 56, or `shows: 50, shows_behind: 50`. The second is all of the layer added to all of what is behind it: `shows: 100, shows_behind: 100`. The third is a quarter of the layer added to all of what is behind it: `shows: 25, shows_behind: 100`. A layer can also be solid (`transparency: 0`) or not seen at all (`transparency: 100`). The build refuses other amounts. `subtract: true` is refused too. The graphics chip can take a layer away from what is behind it, but it cannot take what is behind away from the layer. An amount the game works out as it runs is refused too. A see-through layer of sprites is refused: this build does not make it yet.
  - A layer that takes away what is behind it (`subtract: true`) — **refused**: its graphics chip cannot take what is behind away from the layer. To fix this, take out `subtract: true`.
- `layer` — works: see `layers`.
- `draw_text` — works: the same as on the Advance.
- `draw_number` — works: see `draw_text`.
- `font` — works: a font of the game's own pictures (`pictures:` or `strip:`) draws each character as its picture: a `blit` on a painted screen, a sprite on a tiled one.
- `text_width` — works: the same as on the Advance.
- `text_height` — works: the same as on the Advance.
- `menu` — works: the same as on the Advance.
- `save_var` — **refused**: this build does not keep a save on the memory card yet. To fix this, take the saves out of the game, or leave `:ps1` out of `consoles:`.
- `save_data` — **refused**: see `save_var`.
- `save_list` — **refused**: see `save_var`.
- `part` — works: the same as on the Advance.
- `start_over` — works: the same as on the Advance.
- `clock` — **refused**: this build does not read a clock on a PlayStation yet. Ask the player for the time on a screen of the game's own, if the game needs it.
- `saves_keep_everything` — **refused**: see `save_var`.
- `list` — works: the same as on the Advance.
- `func` — works: `fast:` means nothing on a PlayStation, which runs all of its code alike.
- `call` — works: the same as on the Advance.
- `scene` — works: see `func` for `fast:`.
- `uses` — works: a pack's verbs are verbs of the game's own, and each one has its answer here.
- `data_pack` — works: the program holds what each slot holds, as if the game had written it.
- `table_groups` — works: the build makes a disc with each group on it: an image of its sectors (.bin) and the cue sheet an emulator opens (.cue). Each set of groups has a room in memory as big as its biggest group. `load` reads the group from the disc into the room at the drive's double speed, about 300K a second. The game waits until the group is in, and the music plays on. If the group is in the room already, `load` reads nothing.
- `shell_screen` — works: the program holds nothing of it. Only a build as a shell shows a first screen.
- `dump_func` — **refused**: this build does not list a routine's code for a PlayStation yet.
- `entry` — **refused**: `entry` is raw ARM for the Advance's processor, which a PlayStation does not have.
- `held` — works: a game names the pad's buttons by the shared names: `:a` is Cross, `:b` Circle, `:x` Triangle, `:y` Square, `:l` L1 and `:r` R1, `:l2` L2 and `:r2` R2, with `:select`, `:start` and the D-pad. The pad's own names work too: `:cross`, `:circle`, `:triangle`, `:square`, `:l1` and `:r1`. `player: 2` reads the pad in the second port. `player: 3` and `player: 4` read the pads in a Sony Multitap in the second port, and player 2 is then the pad in its first plug. `player: :any` reads all of them. The build refuses `player: 5` or more, and `players:` more than 4, because it reads four pads. If no Multitap is connected, players 3 and 4 hold no buttons. The console reads the pads while the screen is blank, and a pass uses the reading from the blank before. So a press gets to the game one frame after the pad sees it, as in the console's own games.
- `pressed` — works: see `held`.
- `pulled` — works: 0 or 100. The build reads a digital pad, and each of its buttons is on or off, L2 and R2 too (psx-spx, Controllers). So a button reads 100 while it is held and 0 when it is not.
- `max_players` — works: the same as on the Advance.
- `drawing_for_local_player` — works: the player is always 1: a console is played by one person.
- `mark` — works: the same as on the Advance.
- `players_connected` — works: 1 at the start. A player is connected from the first frame that one of their buttons is down. Then the player stays connected. Players 3 and 4 can connect only through a Multitap in the second port. If no Multitap is connected, the count is 1 or 2.
- `rumble` — works: nothing is felt. The build reads a digital pad, which has no motor, so the game plays the same without it.
- `computer_keys` — works: they are for the game built for a computer (the window, `vblank run`, the web page): the cartridge is built byte for byte as without it.
- `computer_gamepad` — works: they are for the game built for a computer (the window, `vblank run`, the web page): the cartridge is built byte for byte as without it.
- `seed` — works: the same as on the Advance.
- `randomize` — works: the same as on the Advance.
- `roll` — works: the same as on the Advance.
- `rand` — works: the same as on the Advance.
- `chance` — works: the same as on the Advance.
- `random_numbers` — works: the same as on the Advance.
- `sound:` — works: `main_volume:` sets the main volume of the sound chip. It changes the loudness of all songs and effects by the same share.
- `define_sound` — works: the sound chip plays a square as a short recording of one wave, on a voice of its own. A fade moves the voice's loudness a step at a time, at the same pace as on the Advance.
- `beep` — works: see `define_sound`.
- `noise` — works: the sound chip plays the Advance's noise as a recording, at the pitch the game names. A metallic noise is a recording of the Advance's rattle.
- `wave` — works: the waveform is played as a short recording of seven waves. Its loudness is one of the same five steps as on the Advance.
- `stop_wave` — works: the same as on the Advance.
- `song` — works: a part can sit between the speakers. A square, wave or noise part between the speakers (`pan -0.7`) plays from one speaker if that side is two or more times as loud as the other side. If not, it plays from both speakers. A part that plays a recording is heard where `pan` puts it: each voice of the sound chip has a volume for the left speaker and one for the right. A part that plays an FM instrument (`plays:` an `FMInstrument`) is refused: the console has no FM chip to load it into.
- `play_song` — works: the same as on the Advance.
- `stop_music` — works: the same as on the Advance.
- `hold_music` — works: the same as on the Advance.
- `release_music` — works: the same as on the Advance.
- `music_volume` — works: the same as on the Advance.
- `fade_music_in` — works: the same as on the Advance.
- `fade_music_out` — works: the same as on the Advance.
- `sound_driver` — works: A rate it names says how often the driver wakes, not how sound effects count (`sound.md`). The timer (`interrupts_per_second:`) works, with `effects_start: :on_next_tick`, `silent_music_stops_ticks: true`, `effects_at_once:`, a request's `sent_after_rows:`, and `now: true` on a song or a sound effect, which the first wake after the call takes up.
- `sound_driver_clock` — **refused**: this build does not make a sound driver clock that changes yet. To fix this, take out `sound_driver_clock`, or build the game for the Game Boy Color (`consoles: %i[gbc]`).
- `songs` — works: see `song`. A recorded note with `glides: true` carries on the note sounding at a new pitch, loudness and side: it goes on from where it has got to, and the voice is not struck again. A note on the noise voice can have its own `metallic:`, and a note on the wave voice can have its own `wave:`. The note sets them when it starts. If the game sets its music volume, such a note is refused: this build does not make it yet.
- `sound_effects` — works: see `song`. A recorded note of a Score with `note_fade_out:` falls to silence over the frame after it ends, the nearest the mixer can come to a shorter fade.
- `sample` — works: the sound chip plays recordings itself, each on a voice of its own with its own loudness and shape, 16 at once.
- `instrument` — works: see `sample`.
- `chip_song` — works: it plays as the recording the log's writes make (see `sample`), since the console has no AdLib card.
- `chip_effect` — works: see `chip_song`.

## Sound with nothing written

A game with songs or sound effects that writes no `sound_driver` plays on the PlayStation's sound
timer, woken once a frame (59.83 a second), so the music keeps time however long the game's passes
are. A game that only beeps starts no timer.

With `now: true` a request is heard at the next wake, which can be up to a frame after the
call. A faster `sound_driver interrupts_per_second:` hears it sooner, and steps each wobble, swell
and shape that much faster.

## Not made yet

An answer above is what the PlayStation does with a verb. The build for it is still growing,
and a game that reaches one of these steps is refused, naming the step, until it is made.

- fades, lights and screen effects: the verbs `spotlight`, `iris_in`, `iris_out`, `iris_shut?`; the steps `shade_outside`
- sprites and tiled backgrounds: the verbs `canvas`, `tile_pictures`, `pulse`, `tiles`; the steps `copy_tiles`, `box_background`, `copy_owed_tiles`, `load_sprite_tiles`, `affine_background`, `scroll_rows`, `show_held_tiles`, `show_picture_group`
- save memory: the verbs `save_var`, `save_data`, `save_list`, `saves_keep_everything`; the steps `save_init`, `save_store`, `save_write`, `save_erase`, `save_read`, `save_sum`, `save_load_list`, `save_store_list`
- a sound driver clock that changes: the verbs `sound_driver_clock`; the steps `sound_clock`
