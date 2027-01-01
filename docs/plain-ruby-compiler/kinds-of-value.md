# The kinds of value

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

A place that holds two kinds of value is a tagged value:

```ruby
alive = true
alive = hp          # one place, two kinds: a number and a byte that says which kind
```

The table gives the kind of every value the compiler knows, and what each is on the console.



| Kind | On the console | Notes |
|---|---|---|
| Integer | 32-bit signed (`IR::Int32`) | Past 2**31 it wraps, on every lowering alike; Ruby makes a Bignum. The interpreter can be told to stop on a wrap, for a test that wants to know |
| Float | a fraction, fixed point | Precision is the fraction's, not a double's: the one other named difference from Ruby |
| true, false | a flag | |
| nil | a flag or a choice member | |
| Symbol | a state: a number per name | Compared with `==`, called with `call` (a scene or a `func`); `:"level#{n}"` is a state looked up from a number, among the routines declared, and any holder of a state holds it (MadeNameCalls) |
| Mixed (a place given values of two kinds) | a **tagged value**: a number and a byte saying its kind | `alive = hp` after `alive = true`; `[0, 1.5]`; `Array.new(8)` of nils. Every operation checks the tag, as Ruby does. Kept in a place, it warns as a cost; a tagged answer used at once (`lives.nonzero? \|\| 1`) is a test and costs nothing more |
| Part, Struct, Data | a setup object, or a making site's object; its played fields are console variables | Methods walked; `<=>` and `Comparable` compiled |
| Choice | a number over known objects, or an index into one Array | See [making sites and rooms](making-sites-and-rooms.md), "Several known objects in one place" |
| Array of numbers | a list with room | Room below |
| Array of Arrays | a list of lists | Rows of one known size are one block of memory |
| Array of Structs, or of parts | a pool | As today, with Ruby's order of a walk while it changes; an Array of a game class's objects is a pool of their played fields |
| Hash | keyed slots, with room for keys added | Known keys are slots; a played key is looked up |
| String | known text, or played text with a room | Drawn, compared, padded, formatted, logged; see below |
| Range | known, or two played ends | |
| Proc, lambda, Method | known; its body walked where it is called | |
| Enumerator | a known collection and a played position | `steps.next` in a loop the game runs |
| table | as today | |

**Room.** A console sets memory aside before the game starts, so every played collection has a
room. It is, in order: the `capacity:` the game gave; the most items the build can see the
collection hold (its start, and what known loops add); otherwise the `rooms:` setting for that line,
or a default of 16 with a warning naming it. A copy (`sort`, `map`, `select`, `dup`, `first(2)`,
`uniq`, `+`) has a scratch room the size of its source's. Growing past a room stops the game in
plain words. The build has no range analysis, so `Array.new(n, 0)` and `(0...n).map` with a played
`n` take the setting or the default.

**`capacity:`, `width:` and `fast:` in setup.** Setup is real Ruby, and Ruby's `Array.new` refuses
these keywords. While a game builds on the compiler, `Array.new` takes them: VBlank prepends a
method to `Array.new` that, on a thread that is building, takes the three keywords off, makes Ruby's
Array, and keeps the settings in a table keyed by that Array. A call without them is Ruby's own, so
a gem sees no change; a call with them would have raised in Ruby, so nothing that worked changes.

**Built: true or false, then a number** (Kinds::Mixed, MixedCalls). A place the game gives true or false and later a whole
number keeps the number and a byte beside it (0 flag, 1 number), and the build is made again knowing the place is mixed
(Places::MixedPlace, as OrNilPlace). A read walks the call once for each kind, each side of a branch on the byte; the
flag side of `+` stops the game in Ruby's NoMethodError words. A flag and a number are never `==`. A mixed place beside
nil, a fraction or a Symbol is not built yet and stays refused.

A field of an object or Struct in a room (ObjectRoom) keeps a byte list beside the field's list, declared when the
field's site is a MixedPlace, and a read of it is a Mixed over the slot's two entries. An Array item (ArrayRoom#mixed?)
keeps the byte list beside its items the same way and, since every verb that reads items as plain numbers would
answer wrongly, answers the verbs of ArrayCalls::MIXED_ITEM_VERBS (items, size, and the ones that move an item with its byte)
and ArrayCalls::MIXED_WHOLE_VERBS (`sum`, `include?`, `index`, `==`, each item read as a Mixed); a walk with a block reads
each item as a Mixed too. The rest are refused by name, and ArrayRoom#read_number refuses as a net. An Array that setup
fills with both kinds, and one that is empty at first, build the byte list from the start (ArrayRoom#note_started_mixed!). Two Mixed values compared with `==` or a relative (MixedCalls
#mixed_compared_with_mixed) are walked once for each pair of kinds; a number with a Mixed argument is
MixedCalls#mixed_argument_call, which stops as Ruby does for arithmetic or ordering against true or false.

**Built so far: Arrays of numbers that setup made** (RubyCompiler::ArrayRoom, ArrayCalls,
ArraySettings). An Array of whole numbers or of fractions that setup made and per-frame code changes,
reached by a local of setup, a part's or the game block's instance variable, or a known place in
another Array, is a list in memory. Decisions, each the one easiest to undo:

- **Which Arrays change** is found as places are: the first changing call on an Array keys it by its
  path (Places::ArrayKey), and the game is built again knowing it. Every name the walk meets the Array
  by gives one ArrayRoom, so an alias shows every change and `equal?` is known.
- **The size** is known while building where per-frame code only gives items new values
  (Places::ArraySizeKey marks one whose size changes): `size` is a number in the code and a known place
  has no check.
- **The kind** is what setup's items are. An Array setup left empty takes the kind of the first item
  the game gives it (Places::ArrayKindKey): until a build has met that line the Array is walked as the
  empty one it is, and one nothing is ever added to stays so.
- **Flags and Symbols** are a kind of item as well (ArrayRoom::NAMED_KINDS): `true` and `false` are 0 and 1, and a
  Symbol is the number the game gave its name, a byte each. A read gives back the test or the Symbol
  (a State, whose names are any the game gives, since a later write may add one), and a read past the
  end is nil as it is for a table (ArrayRoom#nil_in_item?). One Array holds one kind, and nil beside
  them is refused, as is `sum`, `min` and `max` of them, where Ruby stops with an error the console
  cannot say. An Array of them in a place that holds several Arrays (ArrayPool) keeps a word each, the
  pool's own width. A save record keeps an Array of numbers, fractions, flags or Symbols as its list (`keep taken`), where the game does not change its size and it holds no nil.
- **The room** is `capacity:`, else what setup left in the Array where nothing adds to it, else 16
  (ArrayRoom::DEFAULT_ROOM, which has no source yet) with a warning naming it
  (IR::Guardrails::Checks::ArrayRoomGuessed). A setting by line (`rooms:`) is not built. An item past
  the room stops the game, in the words a full list stops with.
- **`capacity:`, `width:` and `fast:`** reach `Array.new` in setup and in a `once` run while building.
- **Methods**: `[]`, `[]=`, `+=` on an item and its relatives, `size`, `length`, `empty?`, `first`,
  `last`, `<<`, `push`, `append` (one item), `pop`, `shift`, `clear`, `each`, `each_with_index`, `sum`,
  `min`, `max`, `include?`, `equal?` and the questions every object answers. The questions that walk, `find`, `any?`, `all?`,
`none?`, `one?`, `count`, `min_by`, `max_by`, `find_index` and `index`, are written out as the `each` a person
would write (ArrayWalks) and leave at the first item that decides the answer, on an Array, a flag or Symbol Array, an
Array of objects and a Range of numbers alike. `delete(x)` takes every equal item out and gives the item or nil
(ArrayReorders#delete_equal_items). `==` and `!=` of two Arrays the game changes, or of one and an Array of whole
numbers, ask the sizes and then each pair, leaving at the first that differs (ArrayCalls#arrays_equal). `each_slice(n)`
of an Array whose size the build knows, with a whole number of slices and a block that takes `n` names, is a counted
walk (Loops#slices_walk). `tally` is refused in plain words: the Hash it makes has keys the game works out. `each` goes by index and
  asks the size again on every round where the block may change it, as Ruby's does; where every line
  of the block is proven to leave it alone, it is a counted loop.
- **A place** the game works out is checked: a negative one counts from the end. A loop's number below
  the size, a mask and a remainder of a known number are proven in the Array and need no check
  (PerFrameVerbs#place_below), which is read from the value's tree and no analysis of ranges.
- **Where Ruby gives nil** (a read past the end, `pop`, `shift`, `first`, `max` of an empty Array) the
  game goes on with nil as Ruby does where a line handles it (`||`, `nil?`, a test, `&.`, `when nil`),
  which the next reading is told (NilAnswers). Any other such read stops the game there in plain words, at
  the cost of one check. Objects other than `Data` keep no nil yet, so a read of one always stops, and an
  Array of Symbols, of Strings or of true and false gives nil at no cost. A `pop` or `shift` nothing reads
  the answer of does nothing on an empty Array. A write at the size or past it, which makes an Array longer
  in Ruby, stops the game too.
- **A sprite or a background in a place that starts nil** is the thing itself in every body, since a verb
  is handed it while the game is built. A test for nil reads a byte that the line making it clears
  (UnmadeHandles). The tests are played only once the game has settled without them, and one whose
  other side cannot be built is answered by the build, as yes. At most three readings go to it,
  and three more where a line of another side is refused, however many tests there are and however deep
  one is inside another: a
  game that would take more keeps every answer of the build's. (A read past an Array's end on one of those
  sides can take one more, as any such read does.) Where a place that keeps which sprite it holds (below)
  is refused, that place alone is left out. A place that several bodies give a sprite
  each, that one body gives and another sets back to nil, or that is given one on a side of a test,
  keeps the number of the one it holds, or nil's (FixedField#unset_handle_for?,
  HandleGivers where a body gives it one and calls another that gives it another before it reads it,
  NilVariable#write, Walk#note_handle_given_on_side). The answer of a test or a method is such a place
  where one side or way out gives nil and another a sprite (Branches#write_handle_answer). So does a place that
  can hold nil after its sprite is made, where a line tests it for nil: one given a sprite of setup's
  or of another body's, or set to nil by a body too (UnmadeHandles::HeldPlace). `==`, `!=`, `equal?`
  and a `when` between two sprites ask both places for nil: two are equal while both hold nil, and a
  sprite is not equal to a place it has not been given to (NilCalls#compare_of_sprites). Still
  answered yes: a test of an item picked in play from several sprites.
  A written-out Array or Hash takes what such a place holds as its line runs, and a walk of the Array
  is written out item by item (ArrayCalls#walk_of_choices); an Array worked out from it (`dup`, `+`,
  `compact`), or read at a place the game works out, is refused, naming the lines that give the item
  nil or another sprite (ArrayChoiceRefusals, GivenLines).
  A Hash a line makes keeps an item the game works out in a variable of its own: a number, a fraction,
  true or false or a Symbol, and one of those or nil (KnownHashes#held_as_variable?). A game with such
  an item, or with a walk of a sprite beside a value it works out, that also has a nil test of a sprite
  answered by the build is refused by that line (UnmadeHandles#refuse_without_tests!): it would play on that answer unsaid.
  A line that makes several sprites (in the rounds of a loop) gives each a name of its own, the line's and
  which of them it is, so a place given them in turn keeps which it holds as any other does
  (Places#note_made_by_body).
  Whatever holds it, a sprite is not on the screen before its line has run: where the first pass can
  end before that (IR::FirstPass), it starts hidden and its line shows it
  (Builder#hide_sprites_made_late). Any other starts shown, and a console writes it once.
- **`&&`, `||`, `and`, `or` and a `when`'s second test** whose right side does something (a check, a
  change of a number, a write of a local, a `break`, `next` or `return`) are a branch the game takes
  (Branches#joined_test), so `i < q.size && q[i] == 3` reads the item only where Ruby does. On a line of
  their own they are the `if` or `unless` they mean.
- **A method's answer nothing reads** is not worked out: its last line may be an `if` with no `else`
  or a `q.shift`. A writer's answer is read by nothing, since Ruby gives what was assigned.
- **An Array, a Hash or a Set that holds one the game changes, or an object**, is Ruby's own with setup's
  contents, so a `when` that compares it with another is refused, and an Array of Arrays the game changes
  is handed to no verb.
- **`width:`** narrower than a word on an Array of fractions is refused: a fraction fills a word.

Refused for now, each in plain words: an Array made in per-frame code and then changed; a name or a
field given another Array; items of two kinds, flags, Symbols, nil, objects; an Array never changed,
read at a place the game works out (a table); every other Array method; `for` over one; an Array
handed to a verb; one held only by a constant; `start_over` and `keep part:` in a game that changes one;
and a block that runs between two lines of the game that uses one.

What they cost on the Advance is pinned in test/lowering/gba/vblank/ruby_compiler/test_arrays_cost.rb:
what a list by hand costs at a known or proven place, for `+=` on an item, `sum` and `push`. A checked
place and a walked item cost more, each a gap named there.

**Played text** is known pieces, played numbers and played characters, with a room (the most
characters the build can see: a 32-bit number is at most 11; otherwise the setting or a default). It
answers `size`, `+`, `<<`, `*` by a known count, `==`, `center`, `ljust`, `rjust`, `upcase`,
`downcase`, `to_s`, `to_i`, `format` and `String#%` with `%d`, `%s`, `%x` and their widths and
padding, and drawing and logging. A String method with no meaning on the console's text
(`encode`, `unpack1`, a Regexp) on played text is refused.

**Built** (PlayedText, PlayedTexts, TextRoom): played text is a list of character codes, a byte each, made again where
its line runs, as Ruby makes a String. `"HP #{hp}"`, `hp.to_s` (and `to_s(2)`, `to_s(8)`, `to_s(16)`), `+` of words
and text, and `format` or `String#%` of played numbers make it. A number is its digits, with a sign first where it is
below 0, so the words after it move as it grows, as Ruby's do. It answers `size`, `length`, `empty?`, `+`, `<<`, `*` by
a number written out, `==`, `!=`, `===`, `upcase`, `downcase`, `center`, `ljust` and `rjust` by a width and a pad of one
letter written out, `to_i`, `getbyte`, `sum`, `dup` and `to_s`, and `draw_text` draws it as a list of codes.
`format` takes `%d %i %s %x %X %o %b %%`, the flags `-`, `0`, `+` and a space, and a width.

- **The room is counted by the build.** A whole number is at most 11 characters (a sign and ten digits), a piece of
  words is its length, `<<` adds what it is given. No push checks that the room is full. A `<<` on text made outside
  the loop it is in, or in a loop whose rounds only the game can tell, is refused, since that would break the count.
- **Where Ruby gives nil** (`getbyte` past the end) or writes something no digits here do (`%x` of a number below 0,
  which Ruby writes as `..f`) the game stops on that pass in plain words.
- **`digits:` keeps its room.** `draw_text "HP #{hp}", 8, 8, :white, digits: 3` draws the words as
  DSL::TextWithNumbers does: each number right-aligned in a room of 3, so the words after it stay put. It is only
  that, a room the game asked for, and it takes only words written in the call. A tiled screen keeps it too, with 4 as
  the default, since each digit there is a sprite of its own. Without `digits:` on a painted screen, the words are
  spaced as Ruby spaces them: `"HP #{hp}!"` is "HP 5!" and "HP 15!". **A game that drew `"HP #{hp}"` on the compiler
  before and relied on the 4-digit room now gets Ruby's spacing, and adds `digits: 4` to keep the old one.**
- **Costs.** Building a line of words and a number is a few hundred instructions a pass; a format of two numbers in
  widths is about twice that (test_played_text_cost.rb). A text that can hold more than 40 characters warns
  (IR::Guardrails::Checks::PlayedTextLarge). Drawing played text is the real cost: `draw_text` of a list of codes
  (DSL::ListText) takes several times what `draw_number` takes for the same digits. The test pins the gap.
- **Still refused**, each in plain words: a fraction in words (Ruby's `0.5` text), a width, count or pad the game works
  out, a base other than 2, 8, 10 or 16, a letter past ASCII, `%c`, a precision, a text kept in a place that outlives the
  pass or one of several (a test picking between two texts), an Array of played texts, played text handed to a verb
  other than `draw_text`, `call :"level#{level}"` (a Symbol made from text), and every String method with no meaning on the console (`encode`, `unpack1`, a Regexp). On a tiled screen the words are the
  sprites' room, so a String method on them is refused as it was.

