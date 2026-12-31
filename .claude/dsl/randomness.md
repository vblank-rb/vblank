# DSL reference: Randomness

The map of every page is `.claude/rules/dsl-reference.md`. **On this page** has a line for each
verb here; the entries after it tell each one in full.

## On this page

- `seed n`, `randomize`, `roll :hp, 1..6`, `rand(100)`, `rand(1..6)`, `chance(25)`, `items.sample`, `random_numbers`, `srand`.

## In full

- `seed n` / `randomize` — seed the stream. `roll :hp, 1..6` — store a random value. `rand(1..6)` — a random `Value`. `rand(100)` — one from 0 to 99, the same draw as `rand(0...100)`. The number is a whole one above 0. Ruby's `rand`, `rand(0)`, `rand(-3)` and `rand(1.5)` give other things, so the verb refuses them, and the error says what to write. `roll` takes a range only. `if chance(25)` — true 25% of the time.
- **`rand` with numbers the game works out.** The number, and each end of a range, can be one the game picks, if the build can list the values. `rand(car.slowest..car.fastest)` reads both from records. This works in the game loop and in a method. The build writes one line for each value, or for each mix of two ends (at most 64). Sometimes a value leaves nothing to draw, as in `rand(5..3)`. The build then refuses the line. If an `if` round the line, or round each call of its method, tests the value, the build warns instead, and the game stops there. The build cannot list a number that the game counts up or down. For that number, write `rand(1000) % size`.
- **`srand` is refused in a game.** (`srand`) Also `Kernel.srand` and `Random.srand` in setup, or in a method that setup calls. It seeds Ruby's generator, and the game's `rand` draws from the game's own, so the numbers would not be Ruby's. The error names the line and points at `seed n`, `Random.new(n)` and `shuffle(random: Random.new(n))`.
- **Plain Ruby way.** On the compiler, `Random.new(seed)` and its `rand` are these same random numbers: `Random.new(7).rand(1..6)` draws what `seed 7` then `rand(1..6)` draws. They are the game's own numbers, not the ones Ruby's `Random.new(7)` gives. The `rand` in a method of your own object, `Kernel.rand` and `Random.rand` draw from them too, and take a number the game works out wherever the verb does.
- `items.sample` while the game plays — one item of an Array, drawn from these same numbers: `items[rand(0...items.size)]`, one draw, and nil with no draw where the Array is empty. The size of the Array may change as the game plays. `sample(2)` and `sample(random: ...)` are refused. In setup `sample` is Ruby's own, and picks once, as the game is built (test: `test_array_sample.rb`).
- `random_numbers` — **the stream itself, for a `save_data` record to keep**: `keep hearts, random_numbers`. The random numbers are a hidden number the game keeps churning, so a save that leaves it out and a load that puts everything else back roll different numbers from there on — the guard that was going to miss now hits. Kept, a load puts the stream back where the save found it and play goes on exactly as it would have. It is nothing else: the numbers are still read with `rand`, `roll` and `chance`. A record's `reset` (a new game) leaves it rolling on rather than starting it where power-on does, which would play every new game's rolls the same. Keeping it in two records is a friendly error, like any kept thing.
