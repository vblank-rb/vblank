# Setup and per-frame code

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

Two lines of `examples/sparks.rb` show the split:

```ruby
random = Random.new(0x5EED)   # setup: real Ruby, runs once while the game builds
game_loop do                  # per-frame: compiled, runs as the game plays
  sparks << Spark.new(random.rand(0..(screen_width - 2)), 0, random.rand(1..3))
end
```

```
build time (the computer)                      play time (the console)
---------------------------------------        ---------------------------------
VBlank.game block, classes, requires     --->  nothing of this runs
every method that setup calls
once { } blocks
per-frame code is read, not run          --->  the compiled game_loop, scene, func ...
```

The rest of this page gives the rule for each side.



**Per-frame code** is compiled. It is the blocks of the game verbs (`game_loop`, `scene`, `func`,
`once_a_frame`, `every`, `after`, `repeat`, `each_pass`, a timer's `on_tick`, a menu's `item`, a
data pack's `fill_from_copy`), and every method, block and lambda they reach, however many calls
down, in whatever file it is written and however that file was loaded.

**Setup code** runs as real Ruby, once, while the game is built. It is everything else: the
`VBlank.game` block outside the game verbs' blocks, class and module bodies, every method setup
code calls, every `once { }` block and make-once right side (see [making parts once](making-parts-once.md)), and the
files and gems the game loads.

A method is per-frame code because of where it is reached from, not because of what its lines
say: `FadedScreen#step` called from `initialize` runs as Ruby, and called from a scene is compiled.
Decision: the split follows the call, because the same method is often both (a part's `restart`
is called while setting up and by a scene), and Ruby gives it one meaning wherever it is called.

Decision: how a file was loaded decides nothing, and game files load with plain `require` and
`require_relative`. A file loads as ordinary Ruby. When per-frame code calls a method, the
compiler takes the real `Method` from the receiver's real class, reads its `source_location`,
parses that file with Prism (once per file) and finds the `def` or block at that line. So what is
compiled is what per-frame code reaches, never what a file was loaded as. A gem's Ruby method
reached from per-frame code is compiled like the game's own, inside the subset.
`VBlank.require_game_file` exists only because the rewrite must rewrite a file's text before Ruby
loads it; it stays for the rewrite and goes with it. Under the rewrite, the way a file was loaded
chose whether its lines were read as game code, which gave a silent wrong answer whenever the
author picked the other one.

The limits are those of reading the source back. A method with no Ruby source (made by `eval` or a
string `class_eval`, or written in C, as a gem's native method is) reached from per-frame code is
refused with the one error, naming the method and where it was defined. A file changed on disk after
it loaded no longer matches the methods Ruby holds, so the lines `source_location` gives point at
other code. The compiler refuses such a file rather than reading it again: `VBlank.game` notes the
time the game was declared, and a file whose modified time is later, or whose line holds no `def`
or block of that method's name, stops the build with "`hud.rb` changed after it was loaded. To fix
this, build again." Reading it again cannot help, since the classes in memory are the old code and
the compiled code would not match what setup ran.

Setup code sees every game number at its start, since nothing plays while the game is built. Setup
is the build machine's Ruby: `Time.now` there is the time the game was built, and `rand` there is a
number picked once, while building. Both are fine for what setup does (a build stamp, a level laid
out once) and neither ever reaches the console.

Setup is real Ruby, so a setup loop that never ends hangs the build, as Ruby would. A watchdog says
so: a thread that wakes when setup has run for about ten seconds reads the main thread's backtrace
and prints where it is, `Still building after 10 s, at game.rb:12 (n -= 1 while n)`, again while it
runs. Where that line is a `while` or `until` whose test is a bare local holding a number, it adds
the teaching line: every number is true in Ruby, 0 too, so compare it. It is a notice, never a
stop, since heavy setup (unpacking a game's data) can rightly take longer; it costs nothing while
setup runs, with no TracePoint.

