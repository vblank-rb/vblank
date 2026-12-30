# DSL reference: Places

The map of every page is `.claude/rules/dsl-reference.md`. **On this page** has a line for each
verb here; the entries after it tell each one in full.

## On this page

- `place :cube do … end` (with `box`, `disc`, `ball` in it) or `points:, faces:` (data), `viewer` (`look_at`, `orbit`, `glide_to`, `gliding?`, `heading`, `upright_facing`), `draw_place` (`at:`, `facing:`, `sorted:`), `screen_spot`, `change_picture` — 3D, its shapes lit by `sunlight`, its faces by `shading` (`image shading:`), far things faded by `fog`, and shadows, glass and glows
  you see through (`transparency:`, `shows:`).
- Two patterns with no verb of their own: flat pictures that face the viewer, and a sky behind the place.

## In full

A first-person view of a place built from flat faces, seen from a spot the game chooses. The words:
a **place** is points in space and the faces that join them; a **point** is three numbers, across
(x, to the right), up (y) and ahead (z); a **face** is a flat side joining three or four points in
order, with a **picture** on it or in one **color**; a face's **corners** say where on its picture each of its points
falls; a **viewer** is the spot the place is seen from and which way it faces (three arrows of length
one, **right**, **up** and **ahead**). Worked example: `test/console/gba/vblank/builder/test_places_on_the_advance.rb`.

## Declaring a place

- `place :cube do … end` → the place — declare a place. Inside the block, `point x, y, z` makes a
  point and returns its number, and `face a, b, c, d, color: :red` joins three or four points with a
  side of one color: a name, a hex string, or a number `rgb` or `rgb8` gives. No picture is needed.
  `face a, b, c, d, picture: :crate, on_picture: [[0, 0], [64, 0],
  [64, 64], [0, 64]]` joins them with a picture instead. A face has a color or a picture, not both
  (a friendly error). `on_picture:` is one `[across, down]`
  for each point, in the picture's own pixels and in the same order. **The picture repeats past its
  edges like wallpaper**, so a corner can fall at 200 on a picture 64 pixels wide, or at -70, and the
  picture's width and height must each be 1, 2, 4, 8, 16, 32, 64, 128 or 256 pixels (a friendly error
  otherwise). A point's numbers go from -8191 to 8191, with fractions, and so do the viewer's: half of
  what a fraction holds, so no point is ever too far from the viewer to measure. A corner falls from
  -8191 to 8191 picture pixels. The place is written into the cartridge as it is declared (or read
  from the data pack, below) and does not change shape as the game runs. **Each face shows its picture through a slot**, one for each picture
  the place lists, named after it; a place declared in a scene or a `part` the game starts over shows
  each slot its own picture again. A face of one color is not among them: it has no name or number
  for `change_picture`, and it changes no other picture's number. It costs a picture of one pixel for
  each color in the game, and takes `light:` and `shading:` as a picture's face does. Friendly errors: neither a block nor data (the next entry), no faces, a face of other than three or
  four points, a point the place does not have, a picture that is not declared, `on_picture:` that does
  not give one spot for each point, a number out of range, a name with two underscores in a row or one
  at its end, and a second place of the same name.
- **A place from data**, as a game reads a level from a file: `place :mine, points: [[x, y, z], ...],
  faces: [{ points: [0, 1, 2, 3], picture: :rock, on_picture: [[0, 0], [64, 0], [64, 64], [0, 64]],
  light: 0.5 }, ...]`, with no block. Each face is a hash of what `face` takes, its points by their
  number in `points:` (from 0); `light:` may be left out. A face in one color has `color:` in place
  of `picture:` and `on_picture:`, and a color name may be a string. `pictures: %i[rock moss]` lists pictures
  first, as `pictures` does in a block (it works beside a block too), so a face can name its picture
  by its number among them (`picture: 1`), as a level file numbers its pictures; `face` in a block
  takes a number the same way. `shading:` works as for a block. The place is the one the same `point`
  and `face` calls make, checked the same way, and builds the same bytes. A JSON file read with
  `JSON.parse(text, symbolize_names: true)` gives faces as they are wanted: its picture names come as
  strings, and a picture's name may be a string here and in `face` and `pictures`. Friendly errors, each
  naming the point or face by its number in its list: a face naming a point past the points, a face
  of other than 3 or 4 points, a picture number the place does not list or a picture name that is not
  declared, a point that is not three numbers, a face that is not a hash, a key it does not take (or
  string keys), a face with no `points:`, `picture:` or `on_picture:`, both a block and data, and
  `points:` without `faces:` or the other way round. **What it costs**: building costs what the block form
  costs, a small part of a second for a place of about a thousand faces on any console. Drawn whole,
  a floor of about a thousand faces, half of them out of view, draws at least eight times a second on
  the Advance with `perspective: :none` (`PlaceGames.big_floor`, held by a cost test), and takes several
  frames a drawing in perspective; on the PlayStation it takes one frame a drawing without perspective
  and two with `:every_8_pixels` (held by a cost test too). The faces out of view cost little (see
  "How it is drawn"). A game of that size still does best drawing only the faces it can see (`faces:`
  and `window:` below).
- **A place from the data pack**, as a port reads a level from the player's copy (`original.md`):
  `place :mine, points: pack[:points], faces: pack[:faces], faces_used: pack[:sizes].number(0),
  pictures: %i[rock moss lava], shading: :fade`. `points:` and `faces:` are slots of numbers
  `width: :word, signed: true` that the game's unpacking routine writes in VBlank's own layout: a
  point is three numbers, x, y and z; a face is 17 numbers, its picture's number among `pictures:`,
  then for each of four corners its point's number, where it falls on the picture across and down,
  and its light. Every number but a point's or a picture's is a fraction with sixteen bits, 65536
  for one (Descent's own `fix`). A face of three corners gives its third twice. **The game gives the
  most there can be, the pack what is there**: each slot's count is the original's limit, and
  `faces_used:` is one number of the pack, how many faces are drawn (left out, every face of the
  slot). `pictures:` must list the pictures in the order the faces number them; each may be a
  picture of the pack (`image :rock, ..., places: pack[:walls].pixels(...)`). Built all-in-one the
  build reads the slots; with the pack left out it holds none of their numbers and each runtime
  reads them as the game starts. Both draw the same pixels, which are what the same place written in
  Ruby draws. **Nothing in the pack stops the game**: a point or picture number past the place's is
  held to the last one, a count to 0 and the most, and a light to 0..1; nothing is checked as the
  game is built beyond the slots' shapes, so a point past -8191..8191 draws bent. On a cartridge
  (always all-in-one) it draws as any place does. Friendly errors: one of `points:` and `faces:`
  from the pack and the other not, `faces_used:` for a place not from the pack, a slot not of signed
  words or not a whole number of records, no `pictures:`, and `draw_place` or `screen_spot` with
  `at:` or `facing:` (the build must know the points to move a place). Worked example:
  `test/pack_place_games.rb`.
- **Walls whose picture changes**: a door sliding through its frames, a wall of lava, a forcefield.
  Inside the place, `pictures :door0, :door1, :door2` lists pictures the place can show, numbered in a
  row after those listed before (a face's `picture:` lists its picture too, where it first names it);
  list a door's frames first, so they are 0, 1, 2. `hall.picture_number(:door1)` gives a picture's
  number. As the game runs, `change_picture :hall, slot: :door0, to: :door2` points the slot named
  for `:door0` at `:door2`: every face that starts with `:door0` shows `:door2` from that drawing on,
  until the slot is pointed again. `to:` is a picture the place lists, by name or number, or a whole
  number the game works out (`to: frame + hall.picture_number(:door0)`); a worked-out number that is
  not one of the place's pictures is passed over and the slot keeps what it shows. `slot:` is a
  picture's name or number. A place that never changes a picture builds the same as before. Friendly
  errors: a slot or a picture the place does not list, a picture number out of range, and a fraction.
  **Each console**: on the Advance, a change by name is a store; by a worked-out number, about 18
  instructions more than working the number out (two tests and a store). The PlayStation keeps every
  picture the place lists in video memory from the start, so a change copies nothing. The Game Boy
  Color, the Super Nintendo and the Genesis change the slot as well, though they refuse to draw the
  place. Worked examples: `examples/cube3d.rb` (hold START), and `PlaceGames.changing_door` in
  `test/place_games.rb`, a door through three pictures by a worked-out number.

## Boxes, discs and balls

A place's block can name a whole shape, and the points, faces and picture corners are worked out
for it. A shape mixes with `point` and `face` in one place.

```ruby
place :piece do
  disc radius: 0.4, height: 0.16, color: :red
end

place :board do
  box size: [8.4, 0.3, 8.4], at: [0.0, -0.15, 0.0], color: :orange   # its top at height 0
  face point(-4.0, 0.0, 4.0), point(-3.0, 0.0, 4.0), point(-3.0, 0.0, 3.0), point(-4.0, 0.0, 3.0),
       color: :white
end
place(:marble) { ball radius: 0.5, color: :blue }

draw_place :piece, at: [x, 0.0, z], seen_by: eye
```

- `box size:, at: [0, 0, 0], color: or picture:, lit: true` — six sides. `size:` is `[across, up, ahead]`, or
  one number for a cube. **`at:` is the middle of the box.** Each side shows the whole of
  `picture:`, stretched to it, the right way up from outside (on the top, ahead is up; on the
  bottom, near is up).
- `disc radius:, height:, at: [0, 0, 0], sides: 12, color: or picture:, lit: true` — a flat round piece,
  a pillar where it is tall. **`at:` is the middle of its bottom**, so a piece at 0 stands
  on a board whose top is at 0. `height: 0` is a flat round face that shows from above, as a shadow is. `picture:` goes on its top and bottom, the whole of it over the
  circle's square, seen from above with ahead up. With `color:` too, the side is that color (a
  king: a crown on top and a red side); without, the picture goes round the side as well.
- `ball radius:, at: [0, 0, 0], sides: 12, color:, lit: true` — **`at:` is the middle of the ball.** One
  color, no picture.
- `sides:` is how many flat sides go round a disc or a ball, from 3 to 64; a ball has half as many
  from its bottom to its top. A side faces the near edge, so a disc seen from in front has a flat
  side ahead. A disc of 12 is 22 faces and a ball of 12 is 72.
- A shape's size, `at:`, `radius:` and `height:` are numbers written in the game: a place is made
  when the game is built. To move a shape as the game runs, make a place of it alone and draw it
  with `draw_place ..., at:, facing:` (below). The shape's own `at:` is then counted from the
  spot that the drawing gives.
- **A shape is lit.** Without `sunlight` (below), the light comes from above, a little to the left
  of the near side and in front. A top is its color as given, so it matches a face written by hand in
  that color. The near side is darker, then the left, the right, the far side and the bottom, and
  none is black. `lit: false` shows every side in its color as given.
  - In a place **with no shading**, each face's color is darkened, in steps
    of brightness. The Game Boy Advance has eight, so a ball takes at most seven shades of its color,
    the color as given among them, from the screen's 256. The PlayStation has 32, one for each level
    of a color. A picture is shown as it is. A disc with `picture:` and `color:` has a darkened side
    and its picture on top as drawn.
  - In a place **with a shading** (below), the light is each corner's `light:`, smooth over a ball
    and round a disc's side, and sharp at a box's edges. Pictures are lit the same way. The shading
    says what each color becomes, so a color that is not in the shading's `colors:` is not darkened.
  - **The light stays where it is while a shape turns.** A shape drawn turned with `facing:` is lit by
    the way its sides face now, so a crate that turns shows each side brighten and darken as it comes
    round. What the light of a shape is not on turns as it looks: a face written by hand, a shape or
    a drawing with `lit: false`, and a picture in a place with no shading. Setting the light costs a
    little, a side at a time, when a shape faces a different way than the last one drawn of its place,
    and on every draw where the game adds point lights to a place with a shading. `lit: false` on the
    line costs less. The light then turns with the shape, and in a place with a shading there is
    no light.
- Each one **gives back the numbers of its faces**, which `draw_place ..., faces:` takes, to draw
  one shape of a place alone.
- A shape's faces look outward, and each shape is drawn whole from any side. **In a place drawn on
  its own, nothing is sorted by distance between its shapes**: its faces are drawn in the order they
  are declared, a later one over an earlier one, so declare what lies under or behind first. A board
  is declared before the pieces on it. Pieces drawn as places of their own with `at:` are put
  farthest first for you (`draw_place`, below). With `both_sides: true` a shape's far sides are
  drawn too, and can cover its near ones.
- Friendly errors: a size, radius or height that is not more than 0, `size:` that is not one number
  or three, `sides:` outside 3 to 64, `at:` that is not three numbers, `lit:` that is not true or
  false, a shape that reaches past what a place holds, neither `color:` nor `picture:`, both on a box, a picture on a ball, and a
  picture that is not declared or whose sides are not a power of two.

## The light on shapes: `sunlight`

```ruby
sunlight from: [3, 4, -2], color: :yellow, everywhere: rgb(4, 4, 12)
place(:crate) { box size: 2.0, color: :orange }
```

Three things light a picture, and only the first is for shapes. **`sunlight` lights the shapes of a
place** from one direction; **`spotlight`** (`drawing.md`) is a circle of light on the flat screen;
a face's **`light:`** (below) is how bright you make one face of a place lit by a `shading`.

- Give `sunlight` once, before the first `place`. A game has one light, and it does not move.
- `from:` — which way the light is from a shape, `[right, up, ahead]`; a negative ahead is the side
  you look from. Only the direction counts. With `from:`, only a side that looks straight at the
  light is fully bright. Without it, the light comes from where the line above says, and a top is
  fully bright.
- `color:` — the color of a side that faces the light, white if you give none. A side shows its own
  color and the light's together: a white box under a yellow light is yellow, and a red one is red.
- `everywhere:` — the color of a side the light does not reach, a dark gray if you give none. Give a
  dark blue for a night, or `:black` to leave those sides black.
- A color of the light costs nothing as the game runs, because the build works each side's colors
  out. A side still takes one of the same number of steps (eight on the Game Boy Advance).
- In a place lit by a `shading`, the shading decides the colors. `color:` and `everywhere:` can only
  be grays there: they say how bright the brightest and the darkest side are.
- Faces written by hand and shapes with `lit: false` do not change. Pictures on shapes keep their
  colors only in a place with no `shading`: where a shading lights the place, `from:` and a gray
  change how bright they are.
- Friendly errors: a second `sunlight`, one after a `place`, a `from:` that is not three numbers or
  is `[0, 0, 0]`, a `color:` or `everywhere:` that is not a color, and a color that is not a gray
  with a shaded place that has a lit shape.

## Far things in fog: `fog`

```ruby
fog from: 6.0, to: 18.0, color: :gray
draw_place :sun, seen_by: eye, at: [0.0, 8.0, 40.0], fog: false
```

`fog` makes far things fade into one color. A thing nearer to the viewer than `from:` shows its own
color. A thing farther than `to:` shows only the fog's color. Between the two, it fades into the
fog, more the farther it is. The distances are in the place's own units, ahead of the viewer. Clear
the screen in the fog's color for a sky the far things go into.

- Give `fog` once, before the first `place`. `color:` is black if you give none: a color name, a
  hex string or a number `rgb` gives.
- `from:` and `to:` are numbers from 0 to 16000 written in the game. `to:` is more than `from:`.
- `draw_place ..., fog: false` draws that place with no fog, such as a sun or a moon far away.
  `screen_spot` gives the same spot with fog or without.
- A console can fade less smoothly than this. Its page tells how.
- Friendly errors: a second `fog`, one after a `place`, a distance the game works out, `to:` that is
  not more than `from:`, and a color that is not a color.

## The viewer

- `viewer :eye, at: [x, y, z], facing: { right: [1, 0, 0], up: [0, 1, 0], ahead: [0, 0, 1] }` →
  the viewer — the spot a place is seen from, and which way it faces. `facing:` is three arrows,
  each three numbers of length one and square to the other two (a friendly error otherwise); left out,
  the viewer faces along the place's own arrows. A viewer is twelve variables, and the game moves and
  turns it as it runs:
  - `eye.move :ahead, by: 0.05` — along its own arrows: `:ahead`, `:back`, `:left`, `:right`, `:up`,
    `:down`, by a number or a value the game works out (a whole number or a fraction).
  - `eye.turn :left, by: 2` — degrees, `:left`, `:right`, `:up` (tip up) or `:down`; `eye.roll :left,
    by: 2` rolls round the way it faces, `:left` or `:right`. The angle is a number written in the
    game, or a value the game works out (`eye.turn :right, by: spin`): whole or a fraction, below
    nought or past a whole turn (a fraction holds no more than 32767 degrees either way). A written angle's sine and cosine are
    settled while the game is built; a worked-out one reads them from a table of the sine of each
    whole degree (1804 bytes, in the cartridge only of a game that turns by one), stepped between two
    entries for a fraction of a degree, so a whole degree turns exactly as the same number written
    does. **Every turn keeps the arrows square and
    of length one**, so a game can turn for as long as it likes and the place never comes out
    stretched: each turn ends by making ahead length one, taking from up whatever part of it lies along
    ahead, making up length one, and making right from the two.
  - `eye.at x, y, z` and `eye.face right: [...], up: [...], ahead: [...]` — set the spot, or the three
    arrows, from numbers or values the game works out (a game with a flight model of its own hands its
    arrows straight in; they are taken as given, not squared up).
  - `eye.spot`, `eye.right_arrow`, `eye.up_arrow`, `eye.ahead_arrow` — read them back, three fractions
    each; `eye.facing` gives all three arrows as `facing:` takes them.
  - `eye.upright_facing` — the same three arrows with the viewer's tip and roll left out, up being
    straight up. A flat picture drawn with `facing: eye.upright_facing` stands on its foot and turns
    only about its own trunk to face the camera (a tree, a person, a sign); one drawn with
    `facing: eye.facing` faces the camera squarely (a spark, a puff of smoke). Looking straight up
    or down, it faces the way `eye.heading` gives there. Read when the line runs, and it works on
    every console.
  - `eye.heading` — the way the viewer looks round the compass, in degrees: a fraction from 0 up to
    360, for a sky that slides, a compass or a map. **0 is along the place's own ahead, and it grows
    as the viewer turns to its right**: `turn :right, by: 90` adds 90, `turn :left, by: 90` from 0
    gives 270, and `orbit :left` grows it too, since going left round a spot turns the viewer to its
    right. Tipping and rolling do not change it; tipped past straight up or down, the viewer looks
    back the way it came, and reads so. **Within about a degree of straight up or down a rolled view
    can read otherwise**: there is no way round to read off where it looks, so its right arrow gives
    it, which is the way it faced before it tipped, turned by its roll. A camera that looks straight
    down is best put there by `look_at` or one turn, not by many tiny ones: turns of under a quarter
    of a degree can leave it a little past straight down, where it reads the opposite way. It is
    given to the nearest eighth of a degree, so a viewer turned to 90 reads 90; many small turns can
    leave it an eighth out, as they leave the arrows. It is read when the line runs, and it works on
    every console (only sums).
  - **Say what to look at instead of turning** (a game needs no angle for any of these). A spot is
    `[x, y, z]`, or the three one after another: numbers from -8191 to 8191, or numbers the game keeps
    (`piece.spot` of another viewer too). Each leaves the horizon level, so a roll is taken out.
    - A spot can also be an Array of three numbers that the game changes, or one of two that it
      picks: `eye.look_at(turn == 0 ? red_side : white_side)`, `spot[0] += 1.0` then
      `eye.look_at spot`. It is read when the line runs. The same goes for `orbit around:`,
      `glide_to` and `looking_at:`, and for the `at:` of `draw_place` and `screen_spot`. The Array
      must keep three numbers. A row of an Array of rows picked by a number (`sides[turn]`) is not
      built yet: pick the row with `case`, the last row after `else`
      (`case turn when 0 then sides[0] else sides[1] end`), or with `? :`. In a spot picked between
      Arrays, write every number as a fraction: `0.0`, not `0`.
    - `eye.look_at [0, 0, 0]` — turn to a spot from where the viewer stands. A spot straight above or
      below tips it straight up or down and keeps the way round it faced. The spot it stands on changes
      nothing.
    - `eye.orbit :left, around: [0, 0, 0], by: 0.5` — go `by:` degrees further round a spot, `:left`
      or `:right`, at the same height, as far out as the viewer stands now, looking at it. Run it each
      pass for a slow circle (a title screen); in `once_a_frame` for a steady pace whatever a pass
      costs. Straight above the spot, the view spins. Round a spot that stays put, a whole turn brings
      the viewer back to exactly where it was. Round a spot that moves, the distance out is read from
      where the viewer stands each pass, and holds.
    - `eye.glide_to [0, 6, 7], looking_at: [0, 0, 0], frames: 60` (or `duration: 1`, in seconds) — move
      to another view over that many frames. The viewer goes round the spot it will look at, the short
      way (its left where both ways are as short), eases away and in, and turns to the spot as it goes,
      from the way it faced at the start. It steps once a frame, as a fade does, however long a pass
      takes. Two things are not smooth: a rolled viewer is level from the first frame, and from straight
      above the spot to straight below it (or back) there is no way round, so the viewer goes through
      the spot and the view turns over. `eye.gliding?` is a test that holds while it is on its way.
      - **Asking every pass is fine**: the same glide asked again carries on, and once it has arrived it
        stays. A different one, another length too, even half way, starts from where the viewer is. A
        glide to the view the viewer already has does not run, and `gliding?` is false at once. Moving
        or turning the viewer any other way meanwhile stops the glide where the game put it.
      - The checkers swing between turns, each side's view an Array:
        `eye.glide_to(turn == 0 ? red_view : white_view, looking_at: [0, 0, 0], frames: 60)`.
      - **A glide goes to a view that stays put.** One that changes on every pass starts again on every
        pass and hardly moves. To follow a thing that moves, put the viewer there on each pass:
        `eye.at x, 6.0, z - 7.0` then `eye.look_at [x, 0.0, z]`.
    - Friendly errors: a spot that is not three numbers or is out of range, `orbit` other than `:left`
      or `:right`, a `by:` that is not a number, a viewer given where a spot goes, a glide with no
      length, a length that is not a positive whole number or is past 2147483647, and both `frames:` and
      `duration:`.
    - **What they cost**: in cycles, on the Advance (of 280,000 a frame) a `look_at` about 1,800, a step
      of a circle about 1,400 and a frame of a glide about 1,400; on the PlayStation (of 566,000) about
      2,100, 2,100 and 3,800. A `heading` is about 320 on either, and an `upright_facing` under 100 (about 600 to 800 for a viewer that is rolled, or was turned while tipped). Asking again for the glide already under way costs about 300. A game that
      uses any of them carries the table of sines and one of arctangents (about 2K in all), and a game
      that uses none builds the same bytes. They are sums, so they work on every console; `draw_place`
      is refused where it always is.
  - **Where it starts, from the data pack**: `viewer :eye, at: pack[:start].as_numbers(at: 0, count: 3,
    width: :word, signed: true), facing: pack[:start].as_numbers(at: 12, count: 9, width: :word,
    signed: true)`. Each is a slot or view of numbers `width: :word, signed: true`, fractions with
    sixteen bits: three for `at:`, nine for `facing:` (right, up, ahead). Either may be written in
    the game instead. The viewer is set from them where it is declared; the arrows are taken as
    given. A slot of another count or kind is a friendly error.

  Worked example: `examples/cube3d.rb`, a crate flown round with the buttons.

## Drawing a place

- `draw_place :cube, seen_by: eye` — draw the place as the viewer sees it, across the screen or the
  `inside` area it is drawn in. Each point is turned to the viewer, put on the screen, and each face
  filled with its picture, a later face over an earlier one. **A face that reaches nearer than the near
  limit is cut there**, so a wall beside the viewer is drawn up to the limit. **A face is seen from its
  front only**: the side from which its points go round clockwise. Settings: `near: 0.25` (the near
  limit, in wholes, more than 0 and not more than 16), `view_angle: 90` (degrees across, 10 to 170),
  `both_sides: true` (draw a face from behind as well), and **`perspective:`**: how a picture lies on
  a face that leans away. `:every_16_pixels`, the default, works the place on the picture out exactly
  every sixteen pixels across a row and steps straight between, so a wall's picture stays put as you
  move, as other Advance 3D games did. Where a face leans away steeply close by, its distance changes
  fast across a row, and stepping straight for sixteen pixels would put its picture off by a pixel or
  more: there a stretch of sixteen is cut into two of eight. The rule: a stretch is cut when one over
  the distance changes by more than a sixteenth of its value at the stretch's start over eight pixels
  (`Reference#stretch_ends`). Measured across the place tests' faces and `examples/cube3d.rb` and
  `examples/two_rooms.rb` standing, turning and flying, that keeps the picture as close to its exact
  place as `:every_8_pixels` puts it: under a pixel, except on a face seen nearly edge on from very
  near, where even every eight pixels is a few pixels off. `:every_8_pixels` works it out every eight
  pixels, never cut; `:every_pixel` at every pixel; `:none` stretches it straight between the
  corners, cheaper, and it swims on a face that leans steeply. **A place with no shading whose pictures
  are each one pixel, as `color:` faces and shapes are, is drawn `:none`** when a call names no
  `perspective:`. The choice is per call: a game of rooms can draw its near rooms in perspective and
  its far ones with `:none`, as the old games did. A
  setting that is not one of these four is a friendly error. **Needs `screen :bitmap, tear_free: true`** (a friendly error on any
  other screen): a place is drawn over a whole frame, and on one page the player would see it drawn. It
  draws over what is there and clears nothing.

  **Drawing only what the game can see.** A place of many rooms is too much to draw whole, and which
  rooms show, in what order, and how far the look goes is the game's to decide (the old first-person
  games walked from the player's room through each doorway it could see). Two settings and one verb
  let it:
  - `faces: seen` — draw only the faces whose numbers (what `face` gives back) an Array holds, in its
    order, a later one over an earlier. The Array can be one the game changes
    (`seen = Array.new(capacity: 64)`) or one it never changes, such as the faces of one room. Its size
    is read as the drawing starts; a number that is not a face of the place is passed over. Anything but
    an Array of face numbers, an empty one or one that holds fractions, is a friendly error.
  - `window: [left, top, right, bottom]` — hold the faces to a rectangle the game works out as it runs:
    whole numbers or variables, the right and bottom just past the last pixel, as `inside` counts. It is
    held inside the view; the projection does not move. Anything but four whole numbers is a friendly
    error.
  - `corner = screen_spot :rooms, point, seen_by: eye` → `ScreenSpot` — where point `point` (a number
    `point` gave, or a whole-number value) lands, worked out as the game runs exactly as a face's corner
    is: `corner.x`, `corner.y` (the first pixel whose middle is at or past it; off the screen when the
    point is), and `corner.behind?`, true when the point is behind the viewer or nearer than the near
    limit (then `x` and `y` are 0). It takes `near:` and `view_angle:` as `draw_place` does, and the same
    `inside` area, so give it the same. Write it inside `game_loop`: each line keeps its answers in
    variables of its own, worked out each time the line runs. A point the place does not have is a
    friendly error. It works on every console (only sums).

  **Shapes drawn at a spot or turned are drawn farthest first**, so a near piece covers a far one
  in whatever order the game draws them:

  ```ruby
  draw_place :board, seen_by: eye      # no `at:`, so it is drawn where written, under the pieces
  pieces.each { |piece| draw_place :piece, at: [piece.x, 0.0, piece.z], seen_by: eye }
  ```

  - **What is sorted:** `draw_place` lines given `at:` or `facing:`, one after another. A place
    drawn without them is drawn where it is written, over what came before, so draw a board or a
    floor first.
  - **Where a run of them ends:** at the next line that paints anything else (a `clear_screen`, a
    rectangle, words, a picture, a place drawn without `at:` or with `sorted: false`) and at the
    end of the pass. A loop, an `if`, a method you call or the scene you call does not end it.
  - **A run is one viewer's:** it ends too where the next line names another viewer, and where the
    game moves or turns the viewer between two lines, so a split screen or a mirror sorts each
    view from its own eye. A move by a timer's handler ends no run, since it can come at any
    moment: the lines after it draw from where it left the viewer.
  - Each shape is drawn as it stood on its own line, with the pictures, lights and `faces:` it had
    there.
  - **Shapes apart are ordered whole**, and each draws its faces in the order of its shape, as a
    shape on its own does.
  - **Shapes near enough to reach into each other**, such as two robots whose arms cross, are
    sorted face by face, farthest first by each face's middle distance. So one large face, such as
    a floor in one piece, can cover what stands on it: cut it into smaller faces, or give it
    `sorted: false`.
  - **A face lying flat on an earlier face of its shape**, such as an eye on a robot's head or a
    mark on a piece, goes where that face goes, so it shows over it: it faces the same way, all of
    it lies inside that face, and it stands no more than a 32nd of a whole in front.
  - Faces and shapes at the same distance keep the order written.
  - **`sorted: false`** draws a shape where it is written, over what is there.
  - **What it costs:** sorting takes processor time, the most on the Advance. Many small shapes
    that touch cost more than one shape with the same faces, so declare a wall or a pile that
    never moves as one place. Where the game knows the order itself, `sorted: false` saves the
    sorting.
  - **One rectangle for a whole scene**, as over a status panel: draw its shapes in `inside` with
    that rectangle, which draws them quicker than the same `window:` on each.
  - The build makes room for every face a run can hold, so a loop whose turns it cannot count
    (`repeat n` where `n` changes) is a friendly error.

  **A shape drawn where the game says**: a robot that flies and turns in a room, from one shape
  declared once and drawn as many times a pass as there are robots. Declare the shape round its own
  middle (a place like any other), and give the drawing two settings:
  - `at: [x, y, z]` — where the shape's middle (the place's 0, 0, 0) stands now: numbers, or values
    the game works out (whole or fractions).
  - `facing: { right: [...], up: [...], ahead: [...] }` — which way the shape's own arrows point now,
    three arrows of three numbers or values, as `viewer` takes them; left out, the shape faces as it
    was declared. Each arrow is read as `at:` is: its numbers are those it has when the line runs, and
    it can be an Array the game changes or picks. The arrows are taken as given, as `eye.face` takes them, so arrows that are not of
    length one and square to each other draw the shape bent.

  A robot that moves and turns with the viewer's own words keeps a viewer of its own and hands it
  over: `bot = viewer :bot, at: [3.0, 0.0, 8.0]`, `bot.turn :left, by: spin`, then
  `draw_place :robot, seen_by: eye, at: bot.spot, facing: bot.facing`. A game with a flight model of
  its own gives its numbers straight in. `screen_spot :robot, point, seen_by: eye, at:, facing:` with
  the same stance says where a point of the moved shape lands, to the pixel. `window:`, `faces:`,
  `perspective:`, lighting and picture slots work as for a shape drawn where it was declared; the
  slots and the point lights belong to the shape, so every robot drawn from it shows the same. The
  shape where it stands, its points included, must stay within -8191 to 8191, as a place's points
  must. Each drawing at another stance turns the shape's points afresh: they are not shared with a
  drawing at another stance. Friendly errors: `at:` that is not three numbers or values, a written
  number out of range, `facing:` that is not three arrows of three, and written arrows that are not
  of length one and square. A written `at:` is checked, but not where it puts the shape's points: a
  point that lands past the place's reach raises nothing and draws wrong. **What it costs on the
  Advance**: the viewer is moved into the shape's own arrows once a drawing (a routine of 18
  products, about 900 cycles; three subtractions for `at:` alone), and the shape's points are turned
  afresh (a square's four, about 3000 cycles); nothing more for each point than a fixed place's first
  drawing costs. A shape whose spot puts it wholly out of view (behind the viewer, nearer than
  `near:`, or past an edge of the view) is passed over before any point is turned: the ball round
  its points is tested once, about the cost of turning one point, so robots round the player cost
  only for the ones in view. The picture is the same as drawing it. Worked examples in
  `test/place_games.rb`: `PlaceGames.moved_shapes`, one shape drawn at two stances that change every
  pass, `PlaceGames.stance_against_declared`, a moved shape against the same shape declared where it
  stands, and `PlaceGames.shapes_at_edges`, shapes at the edges of the view against the same declared.

  A game of rooms draws each room with its own call, far rooms first: the box round a doorway's
  `screen_spot`s is the window of the room beyond (any corner behind: the whole screen; all behind: not
  seen). Worked example: `examples/two_rooms.rb`.

## Things you can see through

`face`, `box`, `disc` and `ball` take `transparency:`, or `shows:` and `shows_behind:`, as a `layer`
does. What was drawn before then shows through them. Each takes `color:`.

| what you want | words |
|---|---|
| a shadow | `color: :black, transparency: 50` |
| colored glass | `color: :cyan, transparency: 50` |
| a glow | `color: :orange, shows: 100, shows_behind: 100` |
| a faint glow | `color: :orange, shows: 25, shows_behind: 100` |

- `transparency:` is how much of what is behind shows through, from 0 (solid) to 100 (not seen).
  `shows:` and `shows_behind:` are how much of the face and of what is behind it are added
  together, so the two can be more than 100. Each is a number written in the game.
- A see-through face is drawn in its turn, as other faces are: `draw_place` sorts it the same. It
  mixes with what is there when it is drawn. A thing drawn after it covers it.
- The PlayStation's graphics chip mixes three amounts only: `transparency: 50` (to 56), `shows: 100,
  shows_behind: 100` and `shows: 25, shows_behind: 100`. The build refuses other amounts. The window
  of `vblank run` and the web page draw them within one step of color of the PlayStation.
- Two see-through faces over one spot mix twice: two shadows that cross are darker where they do.
  A shape shows its near sides only, as a solid one does, unless it is drawn with `both_sides: true`.
- A see-through face has one color, so `perspective:` has no picture to correct on it, and leaves
  it as it is.
- Not made yet: a see-through picture, an amount that changes as the game runs, a see-through face
  in fog (give that `draw_place` line `fog: false`), and a see-through face on the Game Boy Advance.
  Each is a friendly error.

### A shadow under a thing

Draw the floor, then each shadow where the thing stands, with `sorted: false`, then the things.

```ruby
place(:table) { box size: [8.0, 0.1, 8.0], at: [0.0, -0.05, 0.0], color: :green }
place(:shadow) { disc radius: 0.5, height: 0, color: :black, transparency: 50 }
place(:marble) { ball radius: 0.5, color: :blue }

game_loop do
  clear_screen :black
  draw_place :table, seen_by: eye                                  # the floor first
  draw_place :shadow, seen_by: eye, at: [x, 0.0, z], sorted: false
  draw_place :marble, seen_by: eye, at: [x, height, z]
end
```

`sorted: false` draws the shadow where the line is written: on the floor, under every thing drawn
after it. With many things, draw all the shadows first and then all the things, so the things are
still sorted among themselves.

**What it costs.** To mix, the graphics chip reads each pixel before it writes it. In the emulator
the build is measured in, a see-through face takes the same time as a solid one: a PlayStation
game can draw four panes as large as the screen, or forty small shadows, and still draw 60 pictures
a second. A real console was not measured, so keep large see-through faces few.

## Flat pictures that face the viewer

A tree, a person or a puff of smoke in a 3D scene is often one flat square with a picture on it,
turned to face the camera every time it is drawn. Declare the square as a place of its own, with its
foot at the middle, and give each drawing a spot and the viewer's arrows:

- `facing: eye.upright_facing` — it stands on its foot and turns only about its own trunk: a tree, a
  person, a sign.
- `facing: eye.facing` — it faces the camera squarely, tipping and rolling with it: a spark, smoke.

**See-through pixels** (`:transparent` in the picture's key) cut the shape out of the square. A face
drawn later covers one drawn before, and drawings given `at:` or `facing:` one after another are put
farthest first for you (above), so the game draws them in any order. A camera that looks steeply down
sees the back of an upright picture standing behind the spot under it, and a face is seen from its
front only: give such a drawing `both_sides: true`.

```ruby
screen :bitmap, tear_free: true
image :tree, "." => :transparent, "g" => :green, "b" => rgb(16, 9, 3) do
  <<~ART
    ...gg...
    ..gggg..
    .gggggg.
    gggggggg
    .gggggg.
    ...bb...
    ...bb...
    ...bb...
  ART
end
place(:ground) { box size: [10.0, 0.2, 10.0], at: [0.0, -0.1, 0.0], color: :orange }
place :tree do
  face point(-1.0, 2.0, 0.0), point(1.0, 2.0, 0.0), point(1.0, 0.0, 0.0), point(-1.0, 0.0, 0.0),
       picture: :tree, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
end

Tree = Struct.new(:x, :z)
trees = [Tree.new(-2.0, 1.0), Tree.new(0.0, 3.0), Tree.new(2.0, -1.0)]
eye = viewer :eye, at: [0.0, 4.0, -8.0]
eye.look_at [0.0, 1.0, 0.0]

game_loop do
  eye.orbit :left, around: [0.0, 1.0, 0.0], by: 1
  clear_screen :blue
  draw_place :ground, seen_by: eye

  upright = eye.upright_facing
  trees.each { |tree| draw_place :tree, at: [tree.x, 0.0, tree.z], facing: upright, seen_by: eye }
end
```

## A sky behind the place

A place draws over what is on the screen, so a sky is painted first, each pass, and the place after
it. **A blend** is a few bands of `fill_rect`, each a shade on from the one above. **Far hills or
clouds** are a picture one screen wide, drawn twice side by side and slid by `eye.heading`: at the
usual `view_angle:` the screen is a quarter turn wide, so a quarter turn slides it one screen.

- A sky made as a shape carried at the eye (`draw_place :sky, at: eye.spot`) must have
  `sorted: false`. Without it, it is sorted with the shapes drawn after it, and as the viewer stands
  inside it, it is drawn last and hides what is beyond its walls.
- The picture has no see-through pixels: its own sky color meets the bands above it.
- On the Advance the column a picture is drawn at on this screen must be even, so work out half of it
  and double that.
- A level viewer's horizon is the middle row of the screen. A viewer that looks up or down needs the
  hills moved up or down by the game.

```ruby
screen :bitmap, tear_free: true
pale = rgb(18, 24, 29)
hills = Array.new(32) do |row|
  Array.new(screen_width) { |x| row > 16 + (10 * Math.sin(x * 4 * Math::PI / screen_width)) ? rgb(4, 16, 6) : pale }
end
image :hills, data: hills
place(:platform) { box size: [3.0, 0.4, 3.0], at: [0.0, -0.2, 0.0], color: :orange }
eye = viewer :eye, at: [0.0, 1.5, -5.0]
horizon = screen_height / 2
band = (horizon - 32) / 8
half = screen_width / 2

game_loop do
  eye.orbit :left, around: [0.0, 1.5, 0.0], by: 1

  clear_screen pale
  8.times { |k| fill_rect 0, k * band, screen_width, band, rgb(4 + (2 * k), 10 + (2 * k), 22 + k) }
  # Divide before multiplying: 360 degrees times the width is more than a fraction holds.
  shift = (eye.heading / 90 * half).to_i % half
  left = -shift * 2
  blit :hills, left, horizon - 32
  blit :hills, left + screen_width, horizon - 32
  fill_rect 0, horizon, screen_width, screen_height - horizon, :green

  draw_place :platform, seen_by: eye
end
```

## Lighting a place

Each corner of a face has a light, from 0 (the darkest level) to 1 (the
brightest), blended smoothly across the face, and each pixel is drawn in the colour the game's own
**shading** gives for its colour at the light it has reached. Worked example: `examples/lit_corridor.rb`,
a corridor whose lamp flickers.
- `shading :lamplight, colors: [...], levels: [[...], ...]` — the game's colours (as `rgb` gives, or
  names), and for each level of light, darkest first, one number for each colour: the place in
  `colors:` of the colour it becomes at that level. A game's own shading tables come over as they are
  (32 levels, say). A colour not in `colors:` is drawn as it is. Friendly errors: a level whose length
  is not the number of colours, a place out of range, no levels, a second shading of the same name.
- **A shading from the data pack**: `shading :fade, colors: pack[:palette], levels: pack[:fades]`.
  `colors:` is a slot of colours or a bank of one; `levels:` a slot of numbers `width: :byte, signed:
  false`, each level's places one after another, darkest first, so its count is the levels times the
  colours (Descent's first 32 fade tables of 256 are `count: 32 * 256`). Built all-in-one it is the
  shading the game would write, checked the same way. With the pack left out the build holds zeros of
  their number and every runtime reads them as the game starts; a place past the colours is place 0.
  Friendly errors: one of the two from the pack and the other not, levels that are not bytes or not
  a whole number of levels, and, with the pack left out, a picture given as numbers into it
  (`image ..., shading:`), whose colours the build does not hold.
- **Two places of one colour that darken apart**: a shading finds a pixel's darkening by its colour,
  so where `colors:` holds one colour at two places with different levels (a game's palette nearly
  always repeats some), a picture of colours darkens all of it by the first place's levels.
  `image :wall, width: 64, height: 64, shading: :lamplight, places: [...]` gives the picture as
  NUMBERS into the shading's `colors:` instead, one for each pixel, as a game's own art counts into the
  palette its fade tables were made for: each pixel is the colour at its place, and a face lit by that
  shading darkens each pixel by its own place's levels. Every place is a colour (none is see-through).
  Anything else that draws the picture, and a face lit by another shading, draws its colours. The
  Advance gives each such place a number of its own on the tear-free screen, holding the same colour,
  one of its 256 for each colour and darkening; a screen given `colors:` must hold that colour once more
  for it (a game whose screen list and shading list are one list holds it already). A game that
  gives no picture of numbers builds as before. Friendly errors: a shading not declared yet, `colors:`
  as well, places of the wrong count or that the shading does not hold, and a screen's `colors:`
  with no second slot of the colour. Worked example: `PlaceGames.twin_whites` in `test/place_games.rb`.
- `place :hall, shading: :lamplight do … end` lights the place. `face …, light: 0.5` gives every
  corner of the face that light, and `light: [1.0, 0.5, 0.5, 1.0]` one for each corner in order;
  left out, 1. A number outside 0 to 1 is a friendly error. A light is held to just under 1.
- `hall.point_lights[point] = value` — light the game adds to a point as it runs (a lamp, a flash,
  a flicker), a fraction from a list the place has, one for each point, all 0 at the start. A
  corner's light is its face's `light:` plus its point's, held to 0..1.
- `draw_place :hall, seen_by: eye, lit: false` draws a lit place unlit, as its pictures are.
- On the Advance the levels step evenly across a face whatever the `perspective:`. On the
  PlayStation the light of a large face depends on it (under "Each console"). A light of 0.5 with 8
  levels is level 4. Every lit colour is in the tear-free screen's 256 colours, so a shading of many
  colours takes room there.
- **Each console**: the Advance looks each pixel up in a table the build makes from the shading, so
  every pixel is exactly the colour the shading gives. A lit pixel costs one load more than an unlit
  one: about two thirds again the unlit fill's cost with `:none`, and about half again in
  perspective. A game that lights no place carries none of it. The PlayStation lights a face the way
  its own games did: its graphics chip shades each triangle, carrying a colour at each corner from
  the corner's light and multiplying every texel's red, green and blue by the colour it steps across
  the triangle. So the light falls smoothly rather than in the shading's steps, and a lit face costs
  about what it does unlit however many levels its shading has and however steeply its light falls.
  Where the shading darkens each colour evenly (a game's fade tables), a pixel is mostly within a
  level of the shading's colour. The chip shades a face as two triangles, so a large face that
  leans, drawn with `perspective: :none`, can be many levels off where its light changes across it.
  In perspective the face is cut into pieces and the light holds. Cut a big floor or wall into faces
  of 64 pixels or less on screen, and `:none` holds it too. A face lit at two opposite corners alone
  can be levels off either way, until it is cut into faces that each carry a part of the change. A
  shading that does anything else (a tint, a fog) is drawn as the colour made darker. Any picture
  can be lit there; a picture given as numbers is its colours made darker, as the chip shades by
  colour and reads no tables.

## How it is drawn

For work on VBlank itself: the classes named here are VBlank's own, and a game reaches none of them.

The same on every lowering: the turn, the cut and the projection are statements
the lowering makes like any other (`IR::PlaceDrawing`, fractions with sixteen bits through `mul_fix`
and `div_fix`), and only the fill of a face, of three to eight corners, is written by hand for each
(`Reference#exec_fill_face` is the rule every one follows). So the interpreter and every build draw the same
pixels (but for the PlayStation's faster way, under "Each console").
Each point is turned and put on the screen once, however many faces share it, and once for all the
drawings and `screen_spot`s in a row seen from the same viewer with the same `view_angle:` and `inside`
area, and with the same `near:` or a farther one than the first (`IR::PlaceDrawing::TURN_PARTS`); a
drawing without perspective shares the points one in perspective turned, and on the PlayStation the
other way round too: a game of rooms that asks where each room's corners land and then
draws each room with its own call turns a doorway's corners once, not once for the asking and once
for each room beside it. A `screen_spot` with a nearer `near:` than the drawings' still shares. A
drawing or `screen_spot` handed the same viewer and the same view as the one before it costs a
comparison for each of the viewer's numbers and one for the view, and nothing more: the viewer and the view are
handed over by a routine of the place's own, which writes only what changed, and the points' count is
looked at only when something did (`IR::PlaceDrawing`, "HANDED OVER UNCHANGED"). On a
console whose processor runs its code from a small cache (the PlayStation's) a face's corners are
worked in a loop, so a face's code stays in the cache from one face to the next. **Each point gets a
code as it is turned** (`IR::PlaceDrawing`, "POINT CODES"), as Descent's points did: which edges of the
view it lies past, or that it is behind the viewer. A face whose corners share such a bit (all behind,
or all past one edge of the view) is passed over before any of its corners is read, and a face with no
corner behind is handed to the fill as it is, with none of the cut's tests. Where the near limit was
nearer when the points were turned (a `screen_spot` with its own `near:`), only the behind bit is used,
and the rest goes to the cut as before. A face drawn whole and seen from behind is passed over before
its corners are handed on (on the PlayStation, as they are handed on, in the loop), and on every
console but the PlayStation so is one whose corners all lie between two rows' middles, which draws
nothing (most of a far floor). On the PlayStation a face the graphics chip can draw as it is (up to four
corners; without perspective on the screen, in perspective inside its window and inside one of
the squares it is cut into; its picture reaching no further than the chip's texture coordinates) is
sent to the chip straight from its corners,
and a drawing's corners are kept in the processor's scratchpad, where the fill reads them. On every lowering a
face whose corners, once it is cut at `near:`, all lie past one edge of the screen or the window is
passed over before it is tested for which way it faces or filled, a face reaching behind the viewer
included, so a game that draws a room through a doorway's window pays little for the faces the window
hides. The Advance's fill makes that test itself; every other lowering makes it in the shared drawing,
as the cut hands each corner on (`IR::PlaceDrawing::OUTCODE_EDGES`). **What it
costs on the Advance**, a face covering the whole screen with a picture with no see-through pixel:
about 15 of the console's cycles a pixel with `perspective: :none` (two pixels worked out together
and written as one pair; 30 pictures a second), about 19 with `:every_16_pixels` (each stretch of
sixteen worked out exactly at its far end, then two pixels at a time; 20 a second), about 21 with
`:every_8_pixels` (20 a second; each setting has a loop of its own, made only for a game that draws with it), and about 70 with `:every_pixel`. Most of a pixel's cost in
perspective is the pixel itself; what a stretch costs on top is spread over its pixels. A picture with
see-through pixels (a grate, half of it gaps) costs a few cycles a pixel more: about 22 every sixteen
pixels and 24 every eight, 33 and 37 lit (each held by a cost test). Its loops are made only for a game
that fills a face in perspective with such a picture, and take 1.6 to 2K more of the quick memory for
each setting the game draws with, twice that lit. With `:every_pixel` such a picture has no loop of
its own and costs several hundred a pixel. In perspective, `examples/cube3d.rb` runs at 60 a second as it
starts and `examples/two_rooms.rb` at 15. **Perspective is the same everywhere**: one over each corner's distance travels with its
corner, and the place on the picture is found from it through one shared table (`IR::Reciprocals`),
which every lowering reads, so all of them draw the same pixels. `rom.profile`
names the fill "filling the faces of a place with their pictures".

## Each console

The Advance and the PlayStation draw a place, lit or not (their pages say how). The Game Boy Color, the Super
Nintendo and the Sega Genesis refuse `draw_place` in plain words (see their pages); `screen_spot` works
on all four.

**The PlayStation's faster way.** A `draw_place` line is drawn by the console's maths chip, many
times as fast, lit or not, with `faces:` or not. Light the game adds with `point_lights` costs
little on a drawing where it has not changed; where it has, every face of the place has its
colours worked out again. A face whose picture the game changes (`change_picture`) is drawn so
too where all the place's pictures are of one size, and the slower way where they are not, so
give them one size. In perspective, a face far enough away that its picture would not bend is drawn
so, and a nearer one is cut into pieces the slower way. At the default `view_angle:`, far enough is about four to six
times as far ahead as the face is across from corner to corner (farther with
`perspective: :every_pixel`), so a floor or a wall made of smaller faces is drawn the faster way
from nearer. The chip draws each face the console's own way, so a corner can land a pixel from
where the other consoles put it. Under about a whole from the viewer it can be two or three
pixels out, and can shimmer as the viewer moves, more so in a wide place. A face whose four
points are not in one plane is drawn as two flat halves, either side of the diagonal from its
first corner. The chip holds a place of a limited size: a point can lie up to 128 wholes from
the middle of the place (the middle of the ball that holds its points), whatever its `near:`. It
reaches a limited way from the viewer too. At the default `near:` and `view_angle:` that is 128
wholes ahead and 64 to the side, up or down; from `near: 0.5` it is twice as far, and a nearer
`near:` reaches less far. A narrower `view_angle:` reaches less far too: at `view_angle: 10` it
is 16 wholes ahead and 8 to the side, and at 60, `near: 0.5` gives 128 ahead. So give a large
world `near: 0.5` or more and keep its `view_angle:` wide. A face with a corner farther than the
reach is drawn the slower way; `rom.profile` does not name a face that is slow only for its
distance. Every other line is drawn the slower way, and `rom.profile` names it with the reason.
The two ways can put a shared edge a pixel apart: where faces of a line drawn one way meet faces
of a line drawn the other (a place too big for the faster way beside another, say), a pixel
between them can show what lies behind.
