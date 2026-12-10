# Known and played values

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

A real build of two lines shows the difference:

```ruby
size  = 8 * 2                       # known: 16, worked out while building
lives = 3
game_loop do
  lives -= 1 if pressed(:a)         # played: the console reads the button
  draw_rect_at 10, 10, size, size, :yellow
end
```

```
Set  var=:lives value=Int 3
Loop
  If cond=Pressed :a
    Sub var=:lives operand=Int 1
  DrawRectAt x=Int 10 y=Int 10 w=Int 16 h=Int 16 color=:yellow
```

The 8 * 2 is gone: the cartridge holds 16. The compiler asked of each expression one question,
known or played, and the rest of this page tells how it answers.

```
expression --> a literal, constant, part of setup, pure call on known inputs?  --> known
           -> reads a played place, a verb that answers the console, a call that
               is not pure, or works with one of these?                       --> played
```



The compiler walks per-frame code with an abstract interpreter. Every expression gives one of two
things:

- **known**: a real Ruby object, the same one Ruby would have at that line on every pass. A
  literal, an allowed constant ([constants](constants-and-stand-ins.md)), a part setup made, or the answer of a pure call ([calls](calls.md)) on
  known inputs.
- **played**: a value that lives on the console, given as an IR expression of a kind ([the kinds of value](kinds-of-value.md)).
  Reading a played place gives one, and so does a verb that answers the console's state
  (`pressed(:a)`, `rand`), a call that is not pure, and any working-out that uses one.

What is known is worked out while building and costs the console nothing: `size = 8 * 2` in a
game loop is 16 in the cartridge. A test on a known value is decided while building, and only the
branch Ruby takes is compiled, so `if console == :gbc` costs nothing and may hold code the other
console cannot build.

A per-frame local (first written in per-frame code) is followed as the walk goes: after `x = 3` it
is known, after `x = hp` it is played. Where two paths meet with different values for it (after an
`if` on a played test, round a loop the game runs) it becomes a console variable that holds
whichever the game took. Its start is fresh on each pass, as Ruby's block locals are.

**The walk changes nothing setup made.** It reads real objects and never writes them, never calls
a method that changes one, and never runs code that is not pure ([calls](calls.md)). A change per-frame code
makes to a setup object is a write of a place, which makes that place played; it is not made to the
Ruby object while building.

## When Ruby reads a played value

A played value is what it was where Ruby worked it out, however late the game reads it. A read of a
place gives the place's handle, which the console reads where the statement using it runs, so
`x + (x += 1)` would see the write on its right side, and an Array kept in a local would see its
items change after it was made. So a played operand, an Array's item, a Range's end and a `case`'s
subject are each taken with where the build stood when Ruby worked them out (RubyCompiler::Order),
and at their use the statements recorded since are read: where none can write what the value reads
(IR::Unchanging proves it for each one, from the tree that was recorded, never from how the line
is spelled), the handle is used as it is, at no cost; otherwise the value is copied into a hidden
variable where Ruby read it, and the use reads the copy. A call of a routine, a wait, a value that
reads a button or a list, and a use inside a loop the game runs that opened after the value was
taken have no such proof, and keep a copy. An assignment gives the place it wrote, a compound
assignment reads its place before its right side, and `a, b = b, a` works its whole right side
out before it writes.

## Leaving part way

`return` under a test the game makes, in a game object's method, and `next` under one in a block of
per-frame code, are a flag of the method's or block's own: false where the walk starts it, set
where the game leaves, and every line after one that may set it runs only while it is false. A
method's answer is then a variable each way out writes (RubyCompiler::Exits). Under a known test
the walk only stops walking the path. Leaving inside a loop the game runs sets the flag and
breaks that loop, and each loop around it breaks after the line that may have set the flag; a
known loop around such a way out is walked as the game's, so no round runs after the one that
left. Leaving from inside an expression (`@n += (v > 2 ? (return 4) : 5)`, `if v > 2 && (return 4)`)
ends the line there too: where no loop is around it, the line is walked in a loop of one round, which
leaving breaks out of.

`a && b` and `a || b` on a test the game makes are a test where nothing reads more of them (the test of
an `if`, a `while`, a `!`), and there a number on the right is true. Kept for its value (`x = a > 2 || hp`)
it would be true on one pass and a number on another, a tagged value, so it is refused. An `if` on tests
joined by `&&`, one of which writes a local or leaves, is a branch inside a branch, so its body reads what
they wrote.

