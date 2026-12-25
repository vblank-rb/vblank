# frozen_string_literal: true

require "test_helper"
require "delegate"
require "no_frames_games"

# A game built as a Super Nintendo cartridge and played in bsnes does what the interpreter does,
# pass for pass (SNES::CheckedRun): the game's numbers, its lists, its buttons and its routines, each
# carried out by 65816 code and its runtime. Each test is a small game of its own that leans on one
# of those, read back where a test of the game would read it; a disagreement anywhere along the run
# fails it.
class TestSNESCheckedRun < Minitest::Test
  SNES = VBlank::IR::Backends::SNES

  def test_arithmetic_that_wraps_divides_and_shifts_agrees_with_the_interpreter
    run = checked(frames: 40) do
      a = 7
      b = -3
      c = 0
      game_loop do
        a = (a * 1103) + 12_345
        b = (b - a) / 7
        c = ((a % 97) ^ (b >> 3)) | ((a << 5) & 0xFF00)
      end
    end

    refute_equal 0, run[:a]
  end

  def test_comparisons_clamps_and_turning_round_agree_with_the_interpreter
    run = checked(frames: 30) do
      a = -40
      b = 0
      flags = 0
      game_loop do
        a += 3
        b = a.clamp(-20, 20)
        flags = 0
        flags += 1 if a < 0
        flags += 2 if a <= b
        flags += 4 if a > -5
        flags += 8 if a >= b
        flags += 16 if a == b
        flags += 32 if a != 7
        flags += 64 if a > 0 && b > 10
        b = b.abs - a.flip
      end
    end

    assert_operator run[:flags], :>, 0
  end

  def test_fractions_multiplied_and_divided_agree_with_the_interpreter
    run = checked(frames: 30) do
      speed = 1.25
      at = -3.5
      game_loop do
        at = (at * speed) / 1.75
        speed += 0.125
      end
    end

    assert run[:speed].positive?
  end

  def test_a_list_pushed_shifted_and_read_agrees_with_the_interpreter
    run = checked(frames: 24) do
      trail = list :trail, capacity: 5, width: :byte
      n = 120
      sum = 0
      game_loop do
        n += 3
        trail.push n
        trail.shift if trail.length > 4
        sum = trail[0] + trail[trail.length - 1]
      end
    end

    assert_equal 5 - 1, run.list(:trail).length
  end

  # A run of a table copied into a list lands in the list's own slots: the list declared before it
  # in work RAM keeps what it holds.
  def test_a_table_copied_into_a_list_agrees_and_leaves_the_list_before_it_alone
    run = checked(frames: 6) do
      lut = table :lut, [10, 20, 30, 40, 50], width: :byte, signed: false
      first = list :first, capacity: 3
      narrow = list :narrow, capacity: 4, width: :byte
      at = 0
      got = 0
      first.push 5
      game_loop do
        narrow.copy_from lut, at: at, count: 3
        got = narrow[2] + lut[at]
        at = (at + 1) % 4
      end
    end

    assert_equal [5], run.list(:first)
  end

  def test_a_list_read_out_of_range_stops_the_game_in_the_interpreters_words
    error = assert_raises(VBlank::IR::ProgramError) do
      checked(frames: 5) do
        body = list :body, capacity: 4
        body.push 10
        x = 0
        game_loop { x = body[3] }
      end
    end

    assert_match(/index 3 is out of range for list :body \(valid indexes are 0\.\.0\)/, error.message)
  end

  def test_buttons_held_and_pressed_reach_the_game_on_the_frames_they_are_held
    run = SNES::CheckedRun.new
    run.input_each_frame { |frame| frame % 3 == 1 ? %i[a right] : [] }.run(program_of do
      held_a = 0
      presses = 0
      shoulders = 0
      game_loop do
        held_a += 1 if held(:a)
        presses += 1 if pressed(:right)
        shoulders += 1 if held(:l)
      end
    end, frames: 12)

    assert_equal 4, run[:presses]
  end

  # Each of the ten buttons pressed in turn, alone, a frame apart: each is counted under its own
  # name, so one wired to another's bit shows as a count in the wrong place.
  BUTTONS = %i[a b select start right left up down r l].freeze

  def test_every_button_reaches_the_game_under_its_own_name
    run = SNES::CheckedRun.new
    run.input_each_frame { |frame| frame.even? ? [BUTTONS[(frame / 2) % BUTTONS.size]] : [] }
    run.run(program_of do
      counts = Array.new(BUTTONS.size, 0)
      game_loop do
        BUTTONS.each_with_index { |button, at| counts[at] += 1 if pressed(button) }
      end
    end, frames: 44)

    counts = run.list(:counts)
    assert(counts.all? { |count| count >= 2 }, counts.inspect)
  end

  def test_buttons_held_from_power_on_are_pressed_at_the_first_frame
    run = SNES::CheckedRun.new.hold(:start, :b)
    run.run(program_of do
      started = 0
      game_loop do
        started += 1 if pressed(:start)
        started += 10 if held(:b)
      end
    end, frames: 5)

    assert_operator run[:started], :>, 0
  end

  # A painted screen's first pass ends late in its frame, so the frame's blank, frame 1, has read
  # the controller before the run sees the pass is over. A press on frame 1 alone still reaches
  # the second pass, as it does on the interpreter: 1, where the press was lost it is 0.
  def test_a_press_on_frame_one_reaches_a_game_whose_first_pass_ends_late
    run = SNES::CheckedRun.new
    run.input_each_frame { |frame| frame == 1 ? [:a] : [] }.run(program_of do
      screen :bitmap
      presses = 0
      game_loop do
        clear_screen :black
        presses += 1 if pressed(:a)
        draw_text "HI", 40, 30, :white
      end
    end, frames: 3)

    assert_equal 1, run[:presses]
  end

  # What is left after dividing by a power of two takes the divisor's sign, as Ruby's `%` does: -1
  # % 16 is 15. Counted down through nought and far below it, by 1, 2, 16, 1024 and 2^30.
  def test_what_is_left_by_a_power_of_two_takes_the_divisors_sign
    run = checked(frames: 12) do
      a = 2_000_037
      left = 0
      game_loop do
        left = (a % 1) + ((a % 2) * 10) + ((a % 16) * 100) + ((a % 1024) * 10_000) + (a % 1_073_741_824)
        a -= 777_781
      end
    end

    assert_operator run[:a], :<, 0
  end

  # A run of no frames ends before the first pass is shown: the screen is still switched off, which
  # the interpreter shows as its plain white picture of a display switched off, and the game's numbers
  # are the first pass's.
  def test_a_run_of_no_frames_ends_with_the_screen_still_off
    run = SNES::CheckedRun.new.run(NoFramesGames.room_counting_passes(:snes), frames: 0)

    assert_equal Color.resolve(:white), run.screen.pixel(3, 3)
    assert_equal 0, run[:n]
  end

  # A stand-in for a runtime that lets the screen come on while it sets up: bsnes is made to show red
  # where the real cartridge still has its screen switched off (all colour 0). The run reports the
  # red the console shows, not the interpreter's switched-off white, so a check against the
  # interpreter would fail.
  class ScreenLitWhileSettingUp < SNES::HeadlessRun
    # The emulator, but every pixel of its picture red.
    class RedCore < SimpleDelegator
      RED = VBlank::Graphics::Color.resolve(:red)

      def colors = Array.new(width * height, RED)
    end

    private def power_on
      @core = RedCore.new(@core)
      super
    end
  end

  def test_a_run_of_no_frames_reports_the_picture_shown_when_the_screen_is_on
    run = ScreenLitWhileSettingUp.new.run(NoFramesGames.room_counting_passes(:snes), frames: 0)

    assert_equal Color.resolve(:red), run.screen.pixel(3, 3)
  end

  def test_scenes_picked_by_a_variable_agree_with_the_interpreter
    run = checked(frames: 20) do
      state = 0
      ticks = 0
      scene(:title) { ticks += 1; state = 1 if ticks > 3 }
      scene(:play) { ticks += 10; if ticks > 50 then state = 0; ticks = 0 end }
      game_loop do
        call({ 0 => :title, 1 => :play }, number: state)
      end
    end

    assert_operator run[:ticks], :>, 0
  end

  def test_a_routine_picked_by_a_number_and_a_counted_loop_agree_with_the_interpreter
    run = checked(frames: 12) do
      total = 0
      pick = 0
      func(:one) { total += 1 }
      func(:two) { total += 20 }
      func(:three) { total += 300 }
      game_loop do
        call %i[one two three], number: pick
        pick = (pick + 1) % 4
        repeat(3) { |i| total += i }
      end
    end

    assert_operator run[:total], :>, 0
  end

  def test_a_game_that_halts_ends_where_the_interpreter_ends
    run = checked(frames: 60) do
      x = 0
      game_loop do
        x += 1
        halt if x >= 9
      end
    end

    assert_equal 9, run[:x]
  end

  def test_a_game_that_never_waits_runs_to_its_end
    run = checked do
      # `var`: with no game loop, a plain number is settled when the game is built.
      x = var :x, 5
      x = x * x
    end

    assert_equal 25, run[:x]
  end

  def test_randomness_and_timers_agree_with_the_interpreter
    run = checked(frames: 40) do
      seed 777
      hits = 0
      ticks = 0
      rings = 0
      beat = timer :beat, per_second: 13
      beat.on_tick { rings += 1 }
      game_loop do
        hits += 1 if chance(50)
        ticks = beat.ticks
      end
    end

    assert_operator run[:hits], :>, 0
  end

  # A pass too heavy for one frame spans several, and what keeps real time — `once_a_frame` —
  # moves on by every frame the pass took, on the interpreter too.
  def test_a_pass_that_takes_several_frames_keeps_real_time_as_the_interpreter_does
    run = checked(frames: 12) do
      x = 1
      frames = 0
      passes = 0
      once_a_frame { frames += 1 }
      game_loop do
        passes += 1
        repeat(90) { x = (x * 1103) + 12_345 }
      end
    end

    assert_operator run[:frames], :>, run[:passes], "a pass spanned more than one frame"
  end

  # A game with a song whose passes end all through the frame, some a few lines into the blank. A
  # cartridge as shipped goes straight on from such a pass without waiting for the next blank
  # (Runtime::Frame#emit_sleep_unless_in_blank), so nothing reading it once a frame finds it waiting.
  # That is the console's own player's habit, so the game beeps too: a sound the sound unit's program
  # does not play yet (Lowering::Sound.sound_program?), which keeps the console's player.
  private def passes_ending_in_the_blank
    program_of do
      screen :bitmap
      enable_sound
      song(:tune) { voice(:lead) { 64.times { note :C4, :eighth; note :E4, :sixteenth } } }
      play_song :tune
      beep :high
      work = 0
      size = 0
      game_loop do
        size = (size + 13) % 700
        repeat(size + 100) { work += 1 }
      end
    end
  end

  def test_every_pass_is_checked_where_passes_end_in_the_blank
    run = SNES::CheckedRun.new.run(passes_ending_in_the_blank, frames: 60)

    assert_equal [*1..60, :end], run.moments.map(&:frame)
  end

  # The same game with no beep plays its song on the sound unit's program, where a pass ending in the
  # blank publishes its requests after that blank's mark has gone (Runtime::SoundProgram).
  private def passes_ending_in_the_blank_on_the_sound_program
    program_of do
      screen :bitmap
      enable_sound
      song(:tune) { voice(:lead) { 64.times { note :C4, :eighth; note :E4, :sixteenth } } }
      play_song :tune
      work = 0
      size = 0
      game_loop do
        size = (size + 13) % 700
        repeat(size + 100) { work += 1 }
      end
    end
  end

  def test_every_pass_is_checked_where_passes_end_in_the_blank_on_the_sound_program
    program = passes_ending_in_the_blank_on_the_sound_program
    run = SNES::CheckedRun.new.run(program, frames: 60)

    assert SNES::Lowering::Sound.sound_program?(program)
    assert_equal [*1..60, :end], run.moments.map(&:frame)
  end

  # Eighty sound effects asked in one pass, a wake far over its frame: the checked run fails
  # naming that wake, rather than stopping as if the game were stuck. Built over the bound
  # (EffectWakeCost.passing_over), since a game that fits never overruns.
  def test_a_wake_on_the_sound_program_over_its_frame_fails_the_checked_run_naming_it
    effects = (0...80).to_h { |n| [:"e#{n}", VBlank::Audio::Score.new(tempo: 150, parts: [VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :C5)])])] }
    # In two halves: a loop over all eighty is built as the game's own, and `play` takes a name.
    first, rest = effects.keys.each_slice(40).to_a
    program = VBlank.game("LATE WAKE", consoles: %i[gba snes]) do
      enable_sound
      sfx = sound_effects :sfx, effects
      pass = 0
      game_loop do
        pass += 1
        if pass == 20
          first.each { |name| sfx.play name }
          rest.each { |name| sfx.play name }
        end
      end
    end.program(console: :snes)

    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 30) }
    end
    assert_match(/wake at the blank after pass \d+ took more than its frame/, error.message)
  end

  # One-note effects asked in one pass, the fewest whose wake runs a little over its frame (one fewer
  # ends in it): the next pass is still shown in time, but that blank's wake starts late, so the
  # checked run fails saying the wake ended after the next blank had begun. Built over the bound, as
  # above.
  def test_a_wake_a_little_over_its_frame_fails_the_checked_run
    effects = (0...54).to_h { |n| [:"e#{n}", VBlank::Audio::Score.new(tempo: 150, parts: [VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :C5)])])] }
    program = VBlank.game("LATE END", consoles: %i[gba snes]) do
      enable_sound
      sfx = sound_effects :sfx, effects
      pass = 0
      game_loop do
        pass += 1
        effects.each_key { |name| sfx.play name } if pass == 20
      end
    end.program(console: :snes)

    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 30) }
    end
    assert_match(/wakes: 1 ended after the next blank's words had begun/, error.message)
  end

  # A checked run whose cartridge counts writes dropped from its full queue, or sent and never
  # answered, fails: either way the sound unit missed them. The counts are the test's own, as no
  # game drops any while the emulator's sound unit answers (test_snes_sound.rb has the cartridge's
  # counting).
  def test_writes_dropped_from_a_full_queue_or_never_answered_fail_the_checked_run
    program = program_of { game_loop { enable_sound } }
    from_queue = Class.new(SNES::CheckedRun) { def queue_drops = 2 }
    never_answered = Class.new(SNES::CheckedRun) { def writes_dropped = 2 }

    [from_queue, never_answered].each do |checked|
      error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) { checked.new.run(program, frames: 3) }
      assert_match(/did not answer in time for 2 of the DSP writes/, error.message)
    end
  end

  # What the checked run hears is what a player hears: it plays the cartridge the lowering ships, not one built
  # with bookkeeping for the reader. Both of the sound's builds are held to it, the console's player and the
  # sound unit's program.
  def test_the_checked_run_plays_the_cartridge_a_player_gets
    [passes_ending_in_the_blank, passes_ending_in_the_blank_on_the_sound_program].each do |program|
      shipped = SNES.new.build(program, title: "CHECKED").bytes
      checked = SNES::CheckedRun.new.build(program).bytes

      assert_equal shipped, checked
    end
  end

  # The headless run stops the emulator where each pass has ended (HeadlessRun#watch_pass_ends), so a pass that ends
  # inside a blank and goes straight on is read like any other.
  def test_the_headless_run_reads_each_pass_that_ends_in_the_blank
    run = SNES::HeadlessRun.new.run(passes_ending_in_the_blank, frames: 60)

    assert_empty run.passes_missed
    assert_equal [*1..60, :end], run.moments.map(&:frame)
  end

  def test_a_routine_that_can_call_itself_is_refused_in_plain_words
    program = VBlank::IR::Build.program(
      VBlank::IR::Build.func(:again, VBlank::IR::Build.call(:again)), VBlank::IR::Build.call(:again)
    )
    error = assert_raises(SNES::LoweringError) { SNES.new.build(program) }

    assert_match(/can call itself again/, error.message)
  end

  # Builds a game's cartridge as the lowering does, then writes a branch to itself (BRA -2) over the
  # first instruction the processor runs at power-on, so the cartridge never reaches the end of a
  # pass: a lowering fault that hangs the console, made on purpose.
  class ResetSpins
    BRA_TO_ITSELF = [0x80, 0xFE].freeze

    def build(program, title:)
      rom = SNES.new.build(program, title: title)
      reset = rom.built.code.fetch("rt_reset")
      bytes = rom.bytes.b
      at = (((reset >> 16) - SNES::Linker::FIRST_BANK) * SNES::Linker::BANK_SIZE) + (reset & 0x7FFF)
      BRA_TO_ITSELF.each_with_index { |byte, i| bytes.setbyte(at + i, byte) }
      banks = bytes.bytes.each_slice(SNES::Linker::BANK_SIZE).map { |bank| bank.pack("C*") }
      VBlank::Cartridge::SNESROM.new(banks, title: title, vectors: { reset: reset & 0xFFFF }, built: rom.built)
    end
  end

  # The Super Nintendo run's player (game_player there), playing ResetSpins's cartridges.
  class StuckPlayer < VBlank::Testing::CartridgeCheckedPlayer.for(:snes)
    self.console = :snes

    private def cartridge_builder = ResetSpins.new
  end

  # A cartridge that never ends a pass fails the test through game_player's player, naming the
  # console and the pass: the interpreter ends that pass, so this is a fault of the lowering, never
  # a part the build does not make yet.
  def test_a_cartridge_stuck_in_a_pass_fails_naming_the_pass
    program = program_of { game_loop { wait_vblank } }

    error = assert_raises(Minitest::Assertion) { StuckPlayer.new.run(program, frames: 3) }

    refute_kind_of Minitest::Skip, error, "a stuck cartridge is not a missing feature"
    assert_match(/Super Nintendo/, error.message)
    assert_match(/pass 1\b/, error.message)
  end

  # A Super Nintendo seats four, so a fifth player's buttons reach neither side.
  def test_neither_side_counts_a_player_with_no_controller
    run = SNES::CheckedRun.new.hold(:p5_a).run(program_of do
      connected = 0
      any_a = 0
      game_loop do
        connected = players_connected
        any_a += 1 if held(:a, player: :any)
      end
    end, frames: 4)

    assert_equal 1, run[:connected]
    assert_equal 0, run[:any_a]
  end

  private

  def program_of(&game)
    builder = Builder.new
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program.copy.tap { |program| program.console = :snes }
  end

  def checked(frames: nil, &game)
    SNES::CheckedRun.new.run(program_of(&game), frames: frames)
  end
end
