# Making sites and rooms

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

Two lines that Ruby runs every pass, and what the console does with them:

```ruby
pos = pos + vel + wind          # Vec made each pass, dropped when the sum is kept
spots << Spot.new(1, 2)         # a making site: a slot in a room
```

```
room for Spot (set aside before the game starts)
+------+------+------+------+------+------+------+------+
| slot | slot | slot | slot | free | free | free | free |    <-- each `Spot.new` takes a free slot;
+------+------+------+------+------+------+------+------+        a slot with no holder is free again
```



Every `new` of a class with instance variables or fields, and every `dup`, `clone` and `Data#with`,
reached in per-frame code is a **making site**, whatever its arguments, except inside `once` and a
make-once `||=`. Ruby makes a new object each time the line runs, and so does the game.

Each site has a **room**: a fixed number of objects of its class, set aside before the game
starts. A reference to one is its slot in the room. An object no place outlives the pass with (a
`Vec` made by `pos + vel + wind` and dropped once the sum is kept) gives its slot back when the
pass ends. An object kept in a place that outlives the pass keeps its slot until no place holds it,
which the game counts for that site's objects only. The room is the most the build can see live at
once: the objects one pass makes where every loop is known; otherwise the site's setting,
`VBlank.game ..., rooms: { Vec => 16 }`, or a default of 8. A site with no room the build could see
warns, naming the room and what it costs in memory. Making an object in a full room stops the game
in plain words, naming the class and the room, as a full Array does. The build warns of that stop,
but not where it proves the room is never full (`RoomBound`): every place that keeps an object past
the pass is an Array with a `capacity:`, and those capacities and the most one pass makes come to no
more than the room. The stop itself stays in the cartridge. A game with a `save_data` record always
keeps the warning, since a load gives the Arrays what another run left in them. A part that starts
over as the game plays sets the Arrays again, so it keeps the warning too. Today such a game does not
build at all where it has a room.

An object whose fields only `initialize` sets, and that nothing asks `equal?` or `object_id` of (a
frozen Struct, a Data, most value classes such as `Vec`), is kept by value instead: its fields
travel with it, and it needs no room and no counting.

So `spots << Spot.new(1, 2)` eight times holds eight Spots, `@point = Point.new(1, 1)` sets a new
point, and `pos = pos + vel + wind` builds, as Ruby says.

**Built so far: objects kept by value** (RubyCompiler::Making, Kinds::Made, Kinds::MadeVariable).
A making site's object is never a real Ruby object while the walk holds it: it is its fields, each
known or played. `new` of a Struct or a Data sets the members from the arguments as Ruby's own
`initialize` does (positional or keyword); `new` of a game's class walks its `initialize` with the
object as `self`; `dup`, `clone` and Data's `with` copy the fields there are now. A local of the
pass holds the object as it is, each played field taken as Ruby worked it out (Order); a place that
outlives the pass, or a local a played test or loop writes, holds a variable for each field, so
`pos = pos + vel` and `pos = Vec.new(pos.y, pos.x)` cost what the same lines written with a number
per field cost on the Advance (test/lowering/gba/vblank/ruby_compiler/test_made_objects_cost.rb). A
place setup left holding a real object of a game's own class starts from that object's fields, and
the object is that place's start (Places#kept_start).

Kept by value is exact only while nothing can tell an object from an equal copy, so the rule is
safe by construction, not found case by case:

- Only `initialize` sets a field, and only where it began: a write after the object is made makes
  its site's objects slots of a room instead (below), and a write inside a played test or loop of
  its `initialize` is refused for now.
- `equal?`, `object_id`, `__id__` and `hash` on a made object are refused; `==` of a Struct or Data
  compares members, and a game's own `==` is walked.
- A made object handed to a verb, a core method, a setup Array or a written-out Array is refused,
  so no real Ruby code ever holds one; a game's own method is walked with it.
- A setup object that a place keeps by value, changed through another name (`spawn.x += 1` where
  `pos` started as the same object), is refused whichever line the walk meets first, since Ruby
  would show the change through the place too.

**A once made as the game plays that gives a new object** keeps that one object: its fields are
variables of their own, written on the pass the once runs, and the game may change it after. Every
name for it is the one object, so `equal?` on it is known. It is a room of one, made by the once's
flag rather than counted. The object must be held by nothing else when the once gives it (a local
or a field holding it too is refused), and keeping it in another place is refused for now.

**Built so far: rooms the build can see** (Making#room_slot!, Kinds::HeldObject). A site whose
objects have a field written after they are made (`v.x = 3`, a `bump` changing `@count`) is found
as the walk goes: the first such write stops the build (Making::ChangedAfterMade), and the game is
built again from the start with that site marked, as a `once` made as the game plays is. A place
that held objects of several sites (a local given one under a test) passes on each site it was
given, so a change through it marks them all. In the build after, each time the walk meets the
site is a slot of the site's room: a variable for each field, set where the object is made. Every
name for it is that one object, so a change through one name shows through every other, and
`equal?` is known (one slot is never an object kept by value). A local of the pass given the
object under a test holds that one object; given another, it would be a choice, refused for now.

This is the room the design asks for wherever the build sees every slot: an object no place
outlives the pass with is gone when the pass ends, and the next pass makes it again in the same
slot. Where one slot could hold two of a site's objects at once (a place that lasts past the pass
holds one, a local of the pass is given a second, or the site is in a loop the game runs or a
verb's block, where every round is the same slot), the build stops (Making::NeedsRoom) and starts
again with the class in a room of many slots, below.

**Built so far: the room of many slots** (RubyCompiler::ObjectRoom, Kinds::ObjectReference,
Kinds::RoomField). Decisions, each the one easiest to undo:

- **One room per class, not per site.** A place given objects of two lines (`@ball` made in setup
  and again by a reset line) then holds a number into one room. A class whose objects need one is
  noted by its name and carried into every later build, as a site whose objects change is; from
  then on every object of the class is a slot, made anywhere. A class with no name is refused.
- **What sends a class there**: an object of a room the build can see given to a place that lasts
  past the pass, or to a local that held another; one made in a loop the game runs or a verb's
  block; a change to the fields of an object setup made that a place kept by value; another object
  setup made given to such a place, or to a local the game sets under a test; and `equal?` asked
  of objects kept by value, which a room answers exactly.
- **The size** is the game's setting, `VBlank.game ..., rooms: { Ball => 16 }` (Settings#rooms,
  kept by the class's name). Where the game gives none, a room of a class the game makes no object
  of as it plays holds the objects setup made, and says nothing. A room of a class it does make
  holds 8 more than setup made, or 8 and twice what its Arrays of the class hold where that is
  more, and warns once, naming the class, the size, the memory it takes and the setting
  (IR::Guardrails::Checks::ObjectRoomGuessed). A build learns for the next which classes the game
  makes (PerFrameVerbs#guessed_room_size).
- **The room** is a list for each field (a number or a fraction a word, a flag or a state a byte),
  a list of holders and a list of the pass each slot was last made or let go of in, all set aside
  before the game starts, and a pass number that goes up at the top of each pass of the
  `game_loop`. An object is the number of its slot; every name for it holds that number, so a
  change through one shows through all, and `equal?` is a test of two numbers. A number read from
  a place is taken as Ruby took it (Order), so `old = @ball; @ball = Ball.new; old.move(1)` moves
  the old ball.
- **Holders are counted** for the places that last past the pass (a local or a field of setup's,
  an instance variable of a part or of the game block): a write holds the new slot once more and
  lets go of the old. A local of the pass is not counted, since it is gone when the pass ends. So
  a slot is free when nothing counted holds it and it was not made or let go of in this pass,
  which a local may still read. Making an object looks through the slots for a free one; where
  none is free, the game stops naming the line, the room's size and the setting
  (ObjectRoom#take_slot!). Ruby would have freed some of them; a game that makes many objects in
  one pass and drops them needs a room as big as that pass makes, and so does a loop that gives a
  kept place a new object on every round (`while i < 10; @b = Ball.new(i)`). The stop says so: an
  object made or let go of in a pass keeps its place until the pass ends. Freeing a slot at once
  where the walk proves no local of the pass, nor a value the walk holds for later, can hold it is
  not built.
- **Objects setup made** of such a class each have a slot of their own from power-on, their fields
  set before the game starts (ObjectRoom#pinned_slot). Every name that reaches one, a place the game
  changes or one it never changes, reaches that slot (Making#slot_of_setup_object), so
  `ball = Ball.new; @ball = ball` agrees with Ruby whichever name changes it. Each place the game
  counts that starts holding it is one of its holders from power-on
  (ObjectRoom#counted_start_slot), so its slot is freed as any is once they let go. Where the walk
  reads it through a name the game never changes (a setup local, a field of setup's, a constant),
  no count knows when that name lets go, so the slot is held for the whole game
  (ObjectRoom#held_start_slot); the stop says that too. A `once` that can reach one is made as the
  game plays (Places#played_in), since the slot holds its fields now.
- **The first holder of a new object** set in the lines that run once each time it is made (no
  test or loop the game makes between) sets the slot's holders to one, since a slot found free
  holds nothing, rather than adding one.
- **A field of an object in a room can hold another object**, of its own class or another
  (ObjectRoom#write_object): the number of the held object's slot, in a list of the holder's room.
  The held class needs a room as well, so a class whose objects such a field holds gets one
  (ObjectRoom#refuse_object_outside_room!), small values among them. The field is one of the held object's
  holders, as a place that lasts past the pass is: a write of it holds the new object, then lets go
  of the old. `dup` and `clone` copy the number, so the copy holds the same object and counts as
  a holder of it. A field holds objects of one class. An object setup left in a field of another has a
  slot of its own from power-on, held by that field, and an object may hold itself.
- **A freed object lets go of what it holds when its slot is taken again**
  (ObjectRoom#let_go_of_freed_fields!), not when it is let go of: a local of the pass may still
  hold it, or a later line of the pass put it back in a place. By the time its slot is taken, nothing
  held it when the pass began, so no local of the pass can have reached what it holds, and that is
  free at once where nothing else holds it. So a chain is let go of a link at a time, with no
  recursion and no long walk in one pass. A room found full first has every freed object
  of the rooms that can hold its objects, through any number of fields, let go of what it holds,
  round after round until a round frees nothing (FullRoom#let_go_of_freed!, at most one round
  for each slot and one more), and then looks for a slot again. A game with no object in a field
  has none of this.
- **Decision E**: objects that hold each other in a loop keep their slots when nothing else holds them,
  where Ruby's collector would free them. When a room is full, and not before, the game looks for
  such a loop among the objects that can hold the room's (FullRoom#find_loop!): it takes each
  field's hold off what it holds, so what is left with a holder is held by a place, marks what those
  and the objects of this pass reach, and what is left unreached is held by a loop alone. The stop
  then says that objects that hold each other in a loop keep places in the room, and names each field
  of the loop and the class it holds. Where the game still reaches every object, the stop names no
  loop.
- **`||=` and `&&=`** on a field or a place that holds a number, a state or an object are decided while
  building, since it is never nil or false; on true or false they are refused.
- **`==`, `eql?` and `===` of a Struct that holds objects** ask each member as Ruby's Struct does, and
  only where those before it were equal: whether the two are one
  object, then the member's own method where the game wrote one. A Struct that can hold another of its
  own class is refused, since the walk writes the comparison out and Ruby's goes to any depth.
- **A place that keeps a value by value can start as one holding another object** (`@pair =
  Pair.new(ball, 1)`): the object is kept by value in it, or is its slot where its class has a room,
  and the place counts as a holder of it (Kinds::MadeVariable.started). One that holds itself needs a
  room.

Still refused, each in plain words: a field that holds nil, and a place
that starts as nil (a choice with nil); a `once` made as the game plays that gives an object of a
room; a place or a field given objects of two classes; an object of a room in a written-out Array; an object
kept, or handed to a method, by its own `initialize` (`@me = self`); more objects setup made of one class than the room the
game gave it holds; `object_id` and `hash` of a made object; a game whose per-frame code is outside a
`game_loop`, which has no pass number, and a second `game_loop` in a game with a room, which would
count passes of its own (a `game_loop` inside per-frame code is refused by the walk already);
`start_over` and `keep part:` in a game with a room, since putting a part back would have to put
back each slot's fields and holders with the places that hold them; a block given to `on_tick` as
per-frame code (the walk refuses it whatever it holds), and one given in setup, or a background's
bend, that uses an object of a room or calls a routine that does: it runs between any two lines of
the game, in the middle of a step of a room's too (PerFrameVerbs#refuse_rooms_between_lines!). An `every` or an
`after` block runs where it is written, inside the pass, so a local of the pass it reads holds its
object as it does anywhere else.

What a slot costs on the Advance is pinned in
test/lowering/gba/vblank/ruby_compiler/test_made_objects_cost.rb: with its fields made from numbers
the game works out, what the same fields by hand cost; a field made from a number written in the
game is set where the object is made, where a number by hand stays known until written, a gap to
mend. A parameter a method is given is a copy the build leaves out where the method reads it before
the number it was given from can change (Builder#parameter_copy_variable, IR::UnneededCopies), so
`initialize` costs nothing past a number by hand.
A field of an object in a room costs what the same field kept by hand in a list of numbers costs;
the room costs a search where an object is made, the full-room stop, and the holder counts where a
place is given one, against a list by hand that takes its next item and cannot know whether
something still holds it (KEPT_OBJECT_ROOM there), and one addition a pass. A field of a held object,
read or changed through its holder (`@ship.trail.x += 1`), costs what the same two lists by hand
cost. Giving a field another object costs its counts past a list by hand (HELD_FIELD_COUNTS), and
making an object that holds one costs its room (HOLDER_MADE).

Objects a game keeps in a setup Array are the collections' work, and not built yet (see [the kinds of value](kinds-of-value.md), "Built so far: Arrays of numbers that setup made").

Today's front end's refusal of a part made under `plan unless @planned` (Uses#once_guard_flag)
stays: the compiler refuses that shape too, for the flag that starts as nil, and the instance
variable that holds the part starts as nil too (a choice with nil).

## Several known objects in one place

A played place that holds one of several objects (a Struct made under an `if`, two parts kept in
one name, `pick = big ? sprite_a : sprite_b`) is a **choice**: a small number saying which. A call
on it is a `case` over the objects, each arm compiled with that object known. nil is one of the
choices, so `@point` read before the routine that sets it gives Ruby's `NoMethodError` as a stop,
on the pass it happens. A choice among the things of one Array (`@target = enemies[i]`) is an index
into that Array, one arm whatever the count, since the things share a class.

