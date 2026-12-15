# The debug log

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

Status: the log is a design that is not built yet. `puts` in per-frame code is refused today with
this real message:

```
logtry.rb:7: `puts` cannot run on the console yet.
The plain Ruby compiler builds only part of Ruby so far, and this is not in that part.
To fix this, write that part of the game another way, with what the compiler builds.
```

The design is this:

```ruby
game_loop do
  hp -= 1
  puts hp         # a line of the log, with the frame it was written on
end
```

```
console: line number + played numbers  --->  computer reading the log: Ruby's to_s makes the text
```



`puts hp`, `p hp` and `print "x=#{x}"` in per-frame code write a line to the game's debug log,
with the frame it was written on. In setup code they print while building, as Ruby does.

Each line is kept on the console as a number for its line of source and the played numbers in it,
never as text: the text is made on the computer reading the log, by Ruby's own `to_s` and
`inspect`, so it matches Ruby's output exactly and costs the console a few words a line.

| Where it plays | Where the log goes |
|---|---|
| Interpreter | `interpreter.log`, a list of lines with their frames; a test reads it |
| C, JavaScript and Ruby builds | standard error, and the same list for a test; the browser's console on a web page |
| Each console, in its emulator | a ring in the cartridge's memory, read back each frame by the console's reader (the same seam `Verifier` uses); on the Advance, also mGBA's debug port when it is there |
| `vblank run` | below the window, as it plays |

A full ring drops the oldest line and counts what it dropped. `VBlank.game ..., debug_log: false`
leaves every `puts` out of the cartridge, for a shipped build, and the build says how many it left
out. The log is a new IR kind (`log`), added by the epic's fifth task; it goes in the conformance
fixture and every lowering learns it.

