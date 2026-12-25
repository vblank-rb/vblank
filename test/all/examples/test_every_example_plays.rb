# frozen_string_literal: true

require "test_helper"

# Every example builds and plays, on every run, as the console that run plays games as, for each
# game that names that console. A few frames only: the question is whether it still goes at all,
# and each example's own test says whether it plays right. It reads every example in, so it
# stays on the main Ractor.
#
# An example in FIVE_CONSOLE_EXAMPLES is held to more: it names every one of FIVE_CONSOLES but the
# ones its line leaves out, which every run checks, and it is played longer, with buttons held for
# part of the way. On every run but the interpreter's own that is a build of the game held to the
# interpreter on every pass.
class TestEveryExamplePlays < Minitest::Test
  runs_on_the_main_ractor!

  FRAMES = 4

  # The consoles an example is brought to. The Game Boy Color is not one: its hardware is too tight
  # for most examples, so an example names it only where it already plays well there.
  FIVE_CONSOLES = %i[gba snes genesis ps1 dos].freeze

  # How long one example is watched, and the buttons held in each stretch of those frames.
  # +left_out+ is the consoles it is not brought to: a console where its best version shows about
  # five pictures a second or less, which the example's header says.
  Watch = Data.define(:frames, :held, :left_out) do
    def initialize(frames:, held:, left_out: []) = super

    def buttons(frame) = held.sum([]) { |stretch, keys| stretch.cover?(frame) ? keys : [] }
  end

  # The examples that play on FIVE_CONSOLES. To bring one more: name the consoles in its
  # `consoles:` and give it a line here, long enough to see what it animates go round.
  FIVE_CONSOLE_EXAMPLES = {
    # Two turns of the coin, walked up and left and then down and right.
    "animate" => Watch.new(frames: 48, held: { 7..20 => %i[left up], 27..44 => %i[right down] }),
    # Each ball reaches a wall and turns back, on the biggest screen too.
    "buffered_bounce" => Watch.new(frames: 120, held: {}),
    # The corridor walked backwards to its west end, turned, and walked forward onto the gold in
    # reach: the piece to the north, but the piece to the south on the Super Nintendo, which turns
    # three times as far.
    "corridor" => Watch.new(frames: 72, held: { 2..24 => %i[down], 25..56 => %i[left], 57..69 => %i[up] },
                            left_out: %i[genesis]),
    # Ten digits drifting, long enough for them to reach the walls and turn back.
    "floating_digits" => Watch.new(frames: 120, held: {}),
    # Its three lines are painted once and left standing.
    "font_styles" => Watch.new(frames: 4, held: {}),
    # The same number in two fonts, painted once and left standing.
    "fonts" => Watch.new(frames: 4, held: {}),
    # The cursor tapped two cells left and one back, one up, one down by a button held, and one more
    # down.
    "grid_cursor" => Watch.new(frames: 20, held: {
      3..3 => %i[left], 5..5 => %i[left], 7..7 => %i[right], 9..9 => %i[up], 11..14 => %i[down], 16..16 => %i[down]
    }),
    # The hero walked right along the top of the room, then down, then left into the wall.
    "level" => Watch.new(frames: 70, held: { 1..20 => %i[right], 21..40 => %i[down], 41..60 => %i[left] }),
    # The hero walked right into a pillar, down beside it, then left to the wall.
    "maze" => Watch.new(frames: 70, held: { 1..20 => %i[right], 21..40 => %i[down], 41..60 => %i[left] }),
    # Pac-Man walked up into the pellet above him and then right, and left standing until the ghost
    # catches him and he blinks, on a screen of any size.
    "pacman" => Watch.new(frames: 260, held: { 1..40 => %i[up], 41..56 => %i[right] }),
    # The picture panned to its far edge and back, on a screen it is wider than, then the walk, the
    # walker moved right and down, and back to the picture.
    "panorama" => Watch.new(frames: 220, held: { 181..182 => %i[start], 185..200 => %i[right down],
                                                 205..206 => %i[b] }),
    # The near layer slid right until it comes round, on a screen of any width, then back left.
    "parallax" => Watch.new(frames: 200, held: { 1..150 => %i[right], 151..190 => %i[left] }),
    # Both hands through the tune's first five bars, past the fourth finger's first note.
    "piano" => Watch.new(frames: 340, held: {}),
    # One picture painted once and left standing.
    "pixels" => Watch.new(frames: 4, held: {}),
    # The world panned left and up past its own edge, then right and down until the far edge shows,
    # on a screen of any width.
    "scroll" => Watch.new(frames: 200, held: { 1..40 => %i[left up], 41..190 => %i[right down] }),
    # The hero walked right along the top of the room, then down, then left into the wall.
    "sheet" => Watch.new(frames: 70, held: { 1..20 => %i[right], 21..40 => %i[down], 41..60 => %i[left] }),
    # A spark a frame until every slot is taken, then past it, the oldest given up for each new one.
    "sparks" => Watch.new(frames: 48, held: {}),
    # The heart walked left over one post and past it, then right over both and past the other.
    "sprite_mover" => Watch.new(frames: 80, held: { 5..27 => %i[left], 31..76 => %i[right] }),
    # The inner door opened, right into the cavern and the meadow, back, and the door shut.
    "tiles" => Watch.new(frames: 24, held: {
      3..3 => %i[a], 7..7 => %i[right], 11..11 => %i[right], 15..15 => %i[left], 19..19 => %i[b]
    }),
    # The first player walks into the left and top walls and then the right and bottom ones; where
    # a build seats four, the others join by their own buttons and walk out to a corner each.
    "wanderers" => Watch.new(frames: 460, held: {
      5..150 => %i[left up p2_right p2_up p3_left p3_down p4_right p4_down], 151..460 => %i[right down]
    })
  }.freeze

  # The games of each example that declares one, by the file's name. A game says which file declared
  # it, so it is found whichever test file loaded the example first: a `require` of a file already
  # loaded declares nothing.
  def self.games_by_example
    declaring = Dir[VBlank.root.join("examples/*.rb").to_s].sort.select do |path|
      File.foreach(path).any? { |line| line.match?(/\A[^#]*\bVBlank\.game\b/) }
    end
    declaring.to_h do |path|
      require path
      games = VBlank.registered_games.select { |game| File.identical?(game.declared_in, path) }
      [File.basename(path, ".rb"), games.uniq]
    end
  end

  by_example = games_by_example

  # An example with no game here would have no test of its own, and nothing would say so.
  define_method(:test_every_example_that_declares_a_game_is_played) do
    unplayed = by_example.select { |_, games| games.empty? }.keys
    assert_empty unplayed, "these examples declare a game that no test plays"
  end

  # A key that is no example's name would hold nothing to anything.
  define_method(:test_five_console_table_names_examples_that_play_on_all_five) do
    FIVE_CONSOLE_EXAMPLES.each_key do |example|
      games = by_example.fetch(example, [])
      refute_empty games, "#{example} is not the file name of an example with a game"
      games.each do |game|
        brought_to = FIVE_CONSOLES - FIVE_CONSOLE_EXAMPLES[example].left_out
        assert_equal brought_to, FIVE_CONSOLES & game.consoles, "#{example} is to name these consoles of the five"
      end
    end
  end

  by_example.each do |example, games|
    watch = FIVE_CONSOLE_EXAMPLES[example]

    games.each_with_index do |game, number|
      define_method(:"test_#{example}_#{number}_plays") do
        console = VBlank::Testing.console
        next unless game.consoles.include?(console)

        player = game_player
        player.input_each_frame { |frame| watch.buttons(frame) } if watch
        assert player.run(game.program(console: console), frames: watch ? watch.frames : FRAMES)
      end
    end
  end
end
