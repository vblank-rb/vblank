# frozen_string_literal: true

require "test_helper"
require "many_tiles"

# A scene with tiles of its own is copied into video memory with the screen off, which takes frames.
# The sound driver's wakes come through the copy, each at its moment, and the pass's requests are
# heard by the wakes the interpreter gives them to. The first scene's copy, on the second pass,
# is one of them: the screen is on by then and the wakes' clock has started.
class TestGenesisSceneChangeWakes < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Console = VBlank::Console
  # The tiles of each scene's own background: together more than video memory holds.
  EACH_SCENE = 1000
  # The passes the game changes scene on, and plays a sound of its own on.
  CHANGE_AT = [20, 40].freeze
  PLAIN_PASS = 10
  FRAMES = 60
  RECORDING_RATE = 13_317
  RECORDING_SAMPLES = 20_000

  # How long one wake may follow the one before over the timer's period: the blank, a stride of the
  # line interrupt, and a wake that runs long.
  LATE_LINES = 40
  # Scene sizes whose copies end on one side of a blank and on the other, and a tile or so apart.
  # Found by trying sizes: a change to how long a copy takes moves them.
  EDGE_TILES = [1087, 1088, 1089].freeze
  # How near the mark a blank must come to be on the edge, in the processor's cycles. One taken
  # before the mark runs its interrupt's work first, so it is found further back.
  NEAR_AFTER_CYCLES = 200
  NEAR_BEFORE_CYCLES = 3000
  # The console's clocks to one of the processor's.
  M68K_CYCLE = 7

  def test_wakes_come_through_a_scene_change_at_one_a_frame
    assert_wakes_through_the_changes(60)
  end

  def test_wakes_come_through_a_scene_change_at_two_a_frame
    assert_wakes_through_the_changes(120)
  end

  # Sprites that move and a background bent row by row, over the same changes: the checked run holds
  # every picture to the interpreter's.
  def test_the_picture_after_a_change_is_the_interpreters_with_sprites_moving_and_a_screen_bent
    checked(120, sprites: true)
  end

  def test_the_scenes_tiles_are_the_same_in_video_memory_with_wakes_in_the_copy_as_without_sound
    with_sound = video_memory_after_the_change(game(120))
    without = video_memory_after_the_change(game(nil))

    assert_equal without, with_sound
  end

  # The wakes in the copy cost the change no frame: the game sees as many go by as with no sound.
  def test_a_scene_change_takes_the_same_frames_with_wakes_in_the_copy
    assert_equal checked(nil)[:seen], checked(120)[:seen]
  end

  # A recording playing through both changes is the interpreter's: the same one sounding at every
  # pass, and played out where the chip's clock has it.
  def test_a_recording_plays_through_the_scene_changes
    checked(120, recording: true)
  end

  # The pass is marked as waiting again after the copy, and then sleeps for the blank. A scene
  # changes over and over, so the copy ends all round that blank. Read off the console's own clock:
  # a checked run cannot hold a pass that ends on a blank just after the emulator's last frame.
  def test_a_blank_at_any_moment_round_the_mark_after_the_copy_ends_the_pass
    after = []
    before = []
    blanks_slept = []
    EDGE_TILES.each do |count|
      run = Genesis::HeadlessRun.new.run(game(120, count: count, over_and_over: true), frames: FRAMES * 10)
      arrivals = run.sound_clock.counted_arrivals
      blanks = arrivals.select { |arrival| arrival.kind == :blank }.map(&:cycle)
      marks_after_a_copy(arrivals).each do |at|
        over = (at...arrivals.size).find { |each| arrivals[each].kind == :wait_over } or next
        mark = arrivals[at].cycle
        following = blanks.find { |blank| blank > mark }
        preceding = blanks.reverse_each.find { |blank| blank <= mark }
        after << ((following - mark) / M68K_CYCLE)
        before << ((mark - preceding) / M68K_CYCLE)
        blanks_slept << arrivals[at..over].count { |arrival| arrival.kind == :blank }
      end
    end

    assert_operator before.min, :<, NEAR_BEFORE_CYCLES, "a blank just before the mark"
    assert_operator after.min, :<, NEAR_AFTER_CYCLES, "a blank just after the mark"
    assert_equal [1], blanks_slept.uniq, "the blanks from each mark to its pass's end"
  end

  # The places in +arrivals+ of the marks that follow a copy: the pass was let go for the copy and
  # not over between.
  private def marks_after_a_copy(arrivals)
    copying = false
    arrivals.each_index.select do |at|
      case arrivals[at].kind
      when :wait_serves then copying = true
      when :wait_over then copying = false
      when :wait_marked then next copying
      end
      false
    end
  end

  private def assert_wakes_through_the_changes(rate)
    run = checked(rate)
    wakes = run.sound_clock.counted_arrivals.select { |arrival| arrival.kind == :wake }.map(&:cycle)
    period = Rational(Console::GENESIS.cycles_a_second, rate)
    longest = wakes.each_cons(2).map { |before, after| after - before }.max

    assert_operator wakes.size, :>, FRAMES * rate / 60 / 2, "the wakes were made"
    assert_operator longest, :<, period + (LATE_LINES * Console::GENESIS.cycles_a_line),
                    "the longest between two wakes, in the console's clock"
  end

  private def checked(rate, **options) = Genesis::CheckedRun.new.run(game(rate, **options), frames: FRAMES)

  # Video memory's tiles once the second change has settled, played from power-on.
  private def video_memory_after_the_change(program)
    rom = Genesis.new.build(program)
    VBlank::Diagnostics::Emulator.load_genesis!
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "scene.md") do |core|
      FRAMES.times { core.run_frame }
      core.vram.byteslice(0, 0xC000)
    end
  end

  # Two scenes, each with a background of EACH_SCENE tiles, changing at CHANGE_AT, with a tune on a
  # timer of +rate+ wakes a second (none: no sound), and a chime asked for in a plain pass and in
  # each pass that changes the scene.
  private def game(rate, sprites: false, recording: false, count: EACH_SCENE, over_and_over: false)
    changes = CHANGE_AT
    plain = PLAIN_PASS
    score = VBlank::Audio::Score
    scale = %i[C4 E4 G4 C5].each_with_index.map { |key, i| score::Note.new(at: i * 12, key: key) }
    tune = score.new(parts: [score::Part.new(notes: scale)], tempo: 150, ticks_per_beat: 24, length: 48)
    chime = score.new(plays_once: true, parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :A5, length: 6)])],
                      tempo: 150, ticks_per_beat: 24)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    builder.instance_eval do
      screen :tiled
      first = ManyTiles.declare(self, :one_set, count, :red)
      second = ManyTiles.declare(self, :two_set, count, :green, from: count)
      image(:dot, "#" => :white) { "########\n" * 8 }
      if rate
        enable_sound
        sound_driver interrupts_per_second: rate
        music = songs :music, [tune]
        effects = sound_effects :sfx, { chime: chime }
        music.play 0
      end
      hum = sample :hum, pcm: Array.new(RECORDING_SAMPLES) { |i| (i % 101) - 50 }, rate: RECORDING_RATE if recording
      state = var :state, 0
      pass = var :pass, 0
      seen = var :seen, 0
      x = var :x, 0
      # A second plane under every scene, its rows bent.
      if sprites
        tiles :bar_set, "#" => :dot
        rows = Array.new(EACH_SCENE / ManyTiles::ACROSS) { "# " * (ManyTiles::ACROSS / 2) }
        water = background :water, tiles: :bar_set, map: rows
        water.scroll_each_row { |row| (row / 16) & 7 }
      end
      scene(:one) do
        background :one, tiles: :one_set, map: first
        sprite :dot, at: [x, 40] if sprites
      end
      scene(:two) do
        background :two, tiles: :two_set, map: second
        sprite :dot, at: [x, 80] if sprites
      end
      game_loop do
        pass += 1
        once_a_frame { seen += 1 }
        x += 3
        if over_and_over
          state = 1 if pass % 12 == 0
          state = 0 if pass % 12 == 6
        else
          state = 1 if pass == changes.first
          state = 0 if pass == changes.last
        end
        hum.play if recording && pass == plain
        effects.play :chime if rate && (pass == plain || pass == changes.first || pass == changes.last)
        call({ 0 => :one, 1 => :two }, number: :state)
      end
    end
    builder.finalize_program
    builder.program.copy.tap { |program| program.console = :genesis }
  end
end
