# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"
require "held_keys_profile_tests"

# `rom.profile` — where a game's frames actually went, measured by running it.
#
# These assert what the report says about a program whose shape is known, not the numbers,
# which move whenever the lowering does. The fixture is built so one routine must dominate and
# another must never run at all, because those are the two answers a profile has to get right:
# it has to point at the work, and it must not invent any.
class TestProfiler < Minitest::Test
  include EmulatorSupport
  include HeldKeysProfileTests

  private def held_keys_console = :gba
  private def lacked_button = :x

  # One routine doing nearly all the work, one doing almost none, and one nothing calls.
  private def lopsided_game
    VBlank.build("PROF", console: :gba, code: "PROF", maker: "01", err: nil) do
      screen :bitmap
      clear_screen :black
      x = 0
      y = 0

      func(:the_hot_one) { repeat(2000) { x += 1 } }
      func(:the_cold_one) { y += 1 }
      func(:never_reached) { repeat(2000) { y += 1 } }

      game_loop do
        call :the_hot_one
        call :the_cold_one
      end
    end
  end

  def setup
    require_emulator!
  end

  def test_the_routine_doing_the_work_is_the_one_at_the_top
    result = lopsided_game.profile(out: StringIO.new, frames: 10)

    assert_equal :the_hot_one, result.lines.first.name
    assert_operator result.lines.first.share, :>, 90.0,
                    "a routine doing nearly all the work reads as nearly all the work"
  end

  # The half that matters as much. A profile that names something the game never ran is worse
  # than one that misses something, because it sends somebody to the wrong file.
  def test_a_routine_nothing_calls_does_not_appear
    result = lopsided_game.profile(out: StringIO.new, frames: 10)

    refute_includes result.lines.map(&:name), :never_reached
  end

  def test_almost_everything_is_attributed_to_something_named
    result = lopsided_game.profile(out: StringIO.new, frames: 10)

    assert_operator result.unattributed, :<, 5.0,
                    "what ran outside every routine the build knows about is a rounding error"
  end

  def test_it_reports_the_rate_the_console_produced_and_the_room_left_over
    result = lopsided_game.profile(out: StringIO.new, frames: 10)

    assert_in_delta 60.0, result.fps, 0.5
    refute_predicate result, :dropping_frames?
    assert_operator result.idle_share, :>, 0.0
  end

  def test_the_printed_report_names_the_routine_and_the_memory_it_ran_from
    out = StringIO.new
    lopsided_game.profile(out: out, frames: 10)

    assert_match(/func :the_hot_one/, out.string)
    assert_match(/quick memory|cartridge/, out.string)
    assert_match(/frames a second/, out.string)
  end

  def test_the_same_numbers_come_back_as_data
    out = StringIO.new
    lopsided_game.profile(format: :json, out: out, frames: 10)
    json = JSON.parse(out.string)

    assert_equal 10, json["frames"]
    assert_equal "the_hot_one", json["routines"].first["name"]
    assert_operator json["routines"].first["share"], :>, 90.0
  end

  # A game costs what the player makes it cost, so the buttons held have to reach the
  # measured frames — otherwise every reading is of a game standing still.
  def test_the_buttons_it_is_given_are_held_while_it_measures
    game = VBlank.build("PHLD", console: :gba, code: "PHLD", maker: "01", out: nil, err: nil) do
      screen :bitmap
      clear_screen :black
      x = 0
      func(:only_while_held) { repeat(2000) { x += 1 } }
      game_loop { call :only_while_held if held(:left) }
    end

    still = game.profile(out: StringIO.new, frames: 10)
    trigger = VBlank.build("TRIGGER", console: :gba, out: StringIO.new, err: StringIO.new, profile: false) do
      screen :bitmap
      shots = 0
      func(:fire) { repeat(400) { shots += 1 } }
      game_loop { call :fire if pressed(:a) }
    end
    held_fire = trigger.profile(format: :json, out: StringIO.new, frames: 10, keys: [:a])
    pressed_fire = trigger.profile(format: :json, out: StringIO.new, frames: 10, press: [:a])
    fired = ->(measured) { measured.lines.any? { |line| line.name.to_s == "fire" } }

    refute fired.call(held_fire), "a button held from power-on has no moment it goes down"
    assert fired.call(pressed_fire), "one pressed as the measuring starts does"

    walking = game.profile(out: StringIO.new, frames: 10, keys: [:left])

    refute_includes still.lines.map(&:name), :only_while_held
    assert_equal :only_while_held, walking.lines.first.name
    assert_equal [:left], walking.keys
  end

  # A copy runs no instructions. The console's copy engine stops the processor until it is done,
  # so a routine that starts a whole-screen clear runs a dozen instructions and takes most of a
  # frame. Counted by instructions the sums win; counted by time the clear has to.
  def test_the_time_a_copy_takes_is_charged_to_the_routine_that_starts_it
    game = VBlank.build("PCPY", console: :gba, err: nil) do
      screen :bitmap
      x = 0
      func(:the_clear) { clear_screen :black }
      func(:the_sums) { repeat(200) { x += 1 } }
      game_loop do
        call :the_clear
        call :the_sums
      end
    end

    lines = game.profile(out: StringIO.new, frames: 10).lines.to_h { |line| [line.name, line] }

    assert_operator lines[:the_sums].share, :>, lines[:the_clear].share,
                    "the sums run more instructions"
    assert_operator lines[:the_clear].time_share, :>, lines[:the_sums].time_share,
                    "the clear takes more of the time, all of it in the copy"
  end

  def test_the_printed_report_gives_each_routine_its_share_of_the_time
    out = StringIO.new
    lopsided_game.profile(out: out, frames: 10)

    assert_match(/func :the_hot_one.*% of the time/, out.string)
  end

  # A game whose every pass waits for the screen to leave the break and then to reach +line+,
  # so each pass ends on that line of the next picture whatever the lowering emits.
  private def game_ending_on_line(line)
    VBlank.build("PLIN", console: :gba, err: nil) do
      extend VBlank::Builder::Debug
      screen :bitmap
      spin = 0
      game_loop do
        repeat(100_000, stop_when: read_scanline < 160) { spin += 1 }
        repeat(100_000, stop_when: read_scanline >= line) { spin += 1 }
      end
    end
  end

  # A pass that ends a line late loses a whole picture. The wait at the end of a pass waits for the
  # NEXT break between pictures, so a pass that ends just after one began sleeps until the one
  # after. Measured by rate alone that is a game running at half speed with nothing to say why.
  def test_a_pass_that_ends_just_after_the_break_began_is_reported_with_how_late_it_was
    late = game_ending_on_line(165).profile(out: StringIO.new, frames: 10)

    refute_empty late.late_passes
    assert(late.late_passes.all? { |lines| (5..9).cover?(lines) },
           "each pass had to end about six lines sooner: #{late.late_passes.inspect}")
  end

  def test_the_report_says_a_late_pass_lost_a_whole_picture
    out = StringIO.new
    game_ending_on_line(165).profile(out: out, frames: 10)

    assert_match(/ended after the break between pictures began/, out.string)
    assert_match(/Ending \d+ lines? sooner keeps the picture/, out.string)
  end

  def test_late_passes_come_back_as_data_too
    out = StringIO.new
    game_ending_on_line(165).profile(format: :json, out: out, frames: 10)

    refute_empty JSON.parse(out.string)["late_passes"]
  end

  # The rate is pictures made, one a pass of the game loop, not frames the console slept in. A
  # pass that ends just after a break sleeps until the break after, and where the measured frames
  # do not start at a break that sleep falls in two of them. Read off a real game held in a scene:
  # 157 passes in 240 frames, with a sleep in 223 of them, which read 55.8.
  def test_the_rate_counts_passes_not_frames_with_a_sleep_in_them
    pass = RubyGBAEmulator::Probe::Pass.new(missed: 0, ended_before: 1)
    profile = RubyGBAEmulator::Probe::Profile.new(frames: 240, samples: 0, halted: 0, elsewhere: 0, finished: 223,
                                                 pc: {}, cycles: {}, late: [], cycles_per_frame: 280_896,
                                                 passes: [pass] * 157)

    assert_in_delta 39.3, VBlank::Diagnostics::Profiler.pictures_per_second(profile, 0), 0.05
  end

  def test_a_pass_that_ends_before_the_break_is_not_late
    in_time = game_ending_on_line(150).profile(out: StringIO.new, frames: 10)

    assert_empty in_time.late_passes
    assert_in_delta 60.0, in_time.fps, 0.5
  end

  # A game whose eighth pass places the frame's sprites only after the screen has gone past the
  # next break, to line +gap_until+, and then works on into the picture after it, to line 20, so
  # the pass itself ends with lines to spare. Hand-built, because the gap after the wait holds only
  # what the framework places there, and no DSL game can make that wait for a line.
  private def game_whose_gap_runs_to(gap_until)
    build = VBlank::IR::Build
    spin_until = lambda do |index, test|
      build.repeat(build.int(100_000), index, build.add(:spin, build.int(1)), stop_when: test)
    end
    eighth = build.binop(:==, build.var_ref(:passes), build.int(8))
    program = build.program(
      build.set(:passes, build.int(0)), build.set(:spin, build.int(0)),
      build.loop_(
        build.wait_vblank,
        build.if_(eighth,
                  spin_until.call(:__repeat_1, build.binop(:<, build.read_scanline, build.int(160))),
                  spin_until.call(:__repeat_2, build.binop(:>=, build.read_scanline, build.int(gap_until))),
                  build.present_objects([])),
        build.if_(eighth,
                  spin_until.call(:__repeat_3, build.binop(:<, build.read_scanline, build.int(160))),
                  spin_until.call(:__repeat_4, build.binop(:>=, build.read_scanline, build.int(20)))),
        build.add(:passes, build.int(1)),
      ),
      console: :gba,
    )
    assemble_rom(program, name: "PGAP")
  end

  # The gap after a pass can lose a picture the pass does not. What the framework places after the
  # wait is still in the frame the wait began, so a gap that runs past the next break loses that
  # picture, while the pass after it ends in time. Answered by the emulator's count of breaks begun.
  def test_a_gap_that_ran_past_the_next_break_is_named_with_how_many_lines
    out = StringIO.new
    result = game_whose_gap_runs_to(165).profile(out: out, frames: 12, settle: 0)

    assert_equal 1, result.gap_overruns.size, result.gap_overruns.inspect
    assert_includes 5..9, result.gap_overruns.first.lines
    assert_empty result.late_passes, "the pass itself ended with lines to spare"
    assert_match(/pass 10\b.*updates after the wait ran \d+ lines past the next break between pictures/, out.string)
  end

  def test_a_gap_that_ran_past_the_next_break_comes_back_as_data_too
    out = StringIO.new
    game_whose_gap_runs_to(165).profile(format: :json, out: out, frames: 12, settle: 0)
    overrun = JSON.parse(out.string)["gap_overruns"].first

    assert_equal 10, overrun["pass"]
    assert_includes 5..9, overrun["lines"]
  end

  def test_a_gap_that_ended_in_time_and_a_late_pass_of_its_own_work_name_no_gap
    in_time = StringIO.new
    game_whose_gap_runs_to(150).profile(out: in_time, frames: 12, settle: 0)
    late = StringIO.new
    late_result = game_ending_on_line(165).profile(out: late, frames: 10)

    refute_match(/updates after the wait/, in_time.string)
    assert_empty late_result.gap_overruns
    refute_match(/updates after the wait/, late.string)
  end

  # Additions in each scene's own routine: enough that the two routines do not fit the quick
  # memory together, so each is kept in a set of its own that comes in with its scene. Written as
  # rounds of 60, since a count above 64 is a loop the game runs, which would fit.
  SET_ADDS = 1200

  # A title, then a play scene whose routine runs a game loop of its own for good, the routine kept
  # in the play scene's set. That loop's gap after the wait is the one above's, spinning to line
  # +gap_until+ on the routine's eighth pass before it places the frame's sprites. The scenes are
  # built in the DSL, for their sets, and the spin is put in by hand, as above.
  private def game_whose_set_kept_gap_runs_to(gap_until)
    rounds = SET_ADDS / 60
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      title = 0
      t = 0
      where = 0
      # `var`: only the hand-built IR put in below writes these two, and reads them by name.
      passes = var :passes, 0
      var :spin, 0
      func(:title_work) { rounds.times { 60.times { |n| title += 1 + (n.even? ? 5 : -5) } } }
      func(:play_work) do
        rounds.times { 60.times { |n| title += 1 + (n.even? ? 5 : -5) } }
      end
      scene(:title) { call :title_work }
      scene(:play) { call :play_work }
      game_loop do
        t += 1
        where = 1 if t == 3
        call({ 0 => :title, 1 => :play }, number: :where)
      end
    end
    b.finalize_program
    program = b.program
    give_routine_its_own_game_loop(program, :play_work)
    insert_gap_spin(program.walk.to_a.reverse.find { |node| node.kind == :loop }, gap_until)
    assemble_rom(program, name: "PGSET")
  end

  # A game loop that counts +passes+, put at the end of the routine named +name+. A game does not
  # write a loop inside a routine, so it is added to the built program, as the spin is.
  private def give_routine_its_own_game_loop(program, name)
    build = VBlank::IR::Build
    routine = program.walk.find { |node| node.kind == :func && node.attrs[:name] == name }
    inner = build.loop_(build.wait_vblank, build.add(:passes, build.int(1)))
    inner.parent = routine
    routine.children << inner
  end

  # The loop +inner+ made to spin after its wait to line +gap_until+ on its eighth pass, then place
  # the frame's sprites, as #game_whose_gap_runs_to does.
  private def insert_gap_spin(inner, gap_until)
    build = VBlank::IR::Build
    spin_until = lambda do |index, test|
      build.repeat(build.int(100_000), index, build.add(:spin, build.int(1)), stop_when: test)
    end
    gap = build.if_(build.binop(:==, build.var_ref(:passes), build.int(8)),
                    spin_until.call(:__repeat_1, build.binop(:<, build.read_scanline, build.int(160))),
                    spin_until.call(:__repeat_2, build.binop(:>=, build.read_scanline, build.int(gap_until))),
                    build.present_objects([]))
    gap.parent = inner
    inner.children.insert(inner.children.index { |node| node.kind == :wait_vblank } + 1, gap)
  end

  # A game loop in a routine kept in a swapped set ends its gap at the set's place in the quick
  # memory, which is that routine's only while its set is in. The profile watches it there, and
  # names the gap that ran past the next break as it does for a game loop outside a set.
  def test_a_gap_in_a_routine_kept_in_a_set_that_ran_past_the_next_break_is_named
    rom = game_whose_set_kept_gap_runs_to(165)
    in_time = game_whose_set_kept_gap_runs_to(150)

    assert(rom.built.gap_ends.any? { |site| site[:set] }, "the routine's gap ends in its set")
    overruns = rom.profile(out: StringIO.new, frames: 20, settle: 0).gap_overruns
    assert_equal 1, overruns.size, overruns.inspect
    assert_includes 5..9, overruns.first.lines
    assert_empty in_time.profile(out: StringIO.new, frames: 20, settle: 0).gap_overruns
  end

  # A game with one sprite moving a pixel a pass, whose gap after the wait spins to line +gap_until+
  # before it writes the sprite's row: a line of the picture after the screen has left the break, so
  # the sprite table changes on that row; a line of the break straight away. Hand-built for the reason
  # game_whose_gap_runs_to gives.
  private def game_writing_its_sprite_on_line(gap_until)
    b = VBlank::IR::Build
    spin_until = ->(index, test) { b.repeat(b.int(100_000), index, b.add(:spin, b.int(1)), stop_when: test) }
    spins = []
    spins << spin_until.call(:__repeat_1, b.binop(:<, b.read_scanline, b.int(160))) if gap_until < 160
    spins << spin_until.call(:__repeat_2, b.binop(:>=, b.read_scanline, b.int(gap_until)))
    program = b.program(
      b.screen(:tiled),
      b.bitmap(:dot, width: 8, height: 8, pixels: ([0x7FFF] * 64).pack("v*"), transparent: 0),
      b.object(:ship, poses: %i[dot], pose: b.int(0), x: b.var_ref(:x), y: b.int(20), active: b.int(1)),
      b.set(:x, b.int(0)), b.set(:spin, b.int(0)),
      b.loop_(b.wait_vblank,
              b.if_(b.binop(:>=, b.var_ref(:x), b.int(0)), *spins, b.present_objects([:ship])),
              b.add(:x, b.int(1))),
      console: :gba
    )
    assemble_rom(program, name: "PTEAR")
  end

  # A gap that runs from the break on into the picture tears it, though the pass ends in good time and
  # the gap long before the next break. The report names the pass and what changed late, with the row.
  def test_a_gap_that_runs_into_the_picture_names_the_pass_and_the_rows_its_changes_landed_on
    out = StringIO.new
    result = game_writing_its_sprite_on_line(20).profile(out: out, frames: 6)

    refute_empty result.gaps_into_picture
    assert_empty result.late_passes
    assert_empty result.gap_overruns
    sprites = result.gaps_into_picture.first.writes.find { |write| write.part == :sprites }
    refute_nil sprites, result.gaps_into_picture.inspect
    assert_includes 20..23, sprites.rows.first
    assert_match(/passes? \d+.*updates after the wait went on into the picture/, out.string)
    assert_match(/the sprites: rows? 2\d/, out.string)
  end

  def test_a_gap_that_runs_into_the_picture_comes_back_as_data_too
    out = StringIO.new
    game_writing_its_sprite_on_line(20).profile(format: :json, out: out, frames: 6)
    gap = JSON.parse(out.string)["gaps_into_picture"].first

    assert_operator gap["pass"], :>=, 1
    assert_includes gap["writes"].map { |write| write["part"] }, "sprites"
  end

  # The emulator keeps a fixed number of runs of these changes; a list it cut short says so.
  def test_a_list_of_late_changes_cut_short_says_so
    result = game_writing_its_sprite_on_line(20).profile(out: StringIO.new, frames: 6)
    whole = StringIO.new
    VBlank::Diagnostics::Profiler.render(result, out: whole)
    cut = StringIO.new
    VBlank::Diagnostics::Profiler.render(result.with(gap_writes_missed: 3), out: cut)

    refute_match(/not complete/, whole.string)
    assert_match(/This list is not complete: there was no room for 3 more runs of changes/, cut.string)
  end

  def test_a_gap_that_keeps_to_the_break_reports_nothing_new
    out = StringIO.new
    result = game_writing_its_sprite_on_line(200).profile(out: out, frames: 6)

    assert_empty result.gaps_into_picture
    refute_match(/into the picture/, out.string)
  end

  # A game whose setting up waits for the screen to reach each line of +lines+ in turn, so the pass
  # from power-on ends on the last of them whatever the lowering emits. A line in the picture after
  # one in the break is waited for from below it, so the setting up runs on into the next picture.
  private def game_set_up_until(*lines)
    VBlank.build("PPON", console: :gba, err: nil) do
      extend VBlank::Builder::Debug
      screen :bitmap
      spin = 0
      [0, *lines].each_cons(2) do |before, line|
        repeat(100_000, stop_when: read_scanline < 160) { spin += 1 } if line < before
        repeat(100_000, stop_when: read_scanline >= line) { spin += 1 }
      end
      game_loop {}
    end
  end

  # [breaks it ran through, lines before the next break it ended], from a run from power-on.
  private def first_pass_of(game)
    pass = game.profile(out: StringIO.new, frames: 5, settle: 0).power_on_pass
    [pass.missed, pass.ended_before]
  end

  # How close the first pass came. A game that sets up a little more each time it grows is on time
  # until one day it is not, and a whole picture later when it is; the lines it ended before the
  # break say how near that day is.
  def test_from_power_on_it_says_how_many_lines_before_the_break_the_first_pass_ended
    missed, lines = first_pass_of(game_set_up_until(150))

    assert_equal 0, missed
    assert_includes 6..9, lines
  end

  def test_a_first_pass_that_ended_late_says_how_many_lines_after_the_break_began
    missed, lines = first_pass_of(game_set_up_until(165))

    assert_equal 1, missed
    assert_includes(-9..-5, lines)
  end

  # Setting up that takes more than a frame runs through a break, and then the question is how
  # near it is to running through one more.
  def test_a_first_pass_that_ran_into_the_next_picture_says_the_lines_before_the_next_break
    missed, lines = first_pass_of(game_set_up_until(165, 20))

    assert_equal 1, missed
    assert_includes 136..139, lines
  end

  def test_the_report_says_how_many_lines_the_first_pass_had_to_spare
    out = StringIO.new
    game_set_up_until(150).profile(out: out, frames: 5, settle: 0)

    assert_match(/first pass after power-on ended \d+ lines before the break between pictures/, out.string)
  end

  def test_the_report_says_how_late_the_first_pass_was
    out = StringIO.new
    game_set_up_until(165).profile(out: out, frames: 5, settle: 0)

    assert_match(/first pass after power-on ended \d+ lines into the break between pictures, so the game showed its first picture a picture later\. Ending \d+ lines sooner/, out.string)
  end

  # Setting up that is still running when the measuring stops is said, not left out: "we did not
  # see it end" must never read as "there was nothing to see".
  def test_a_first_pass_that_did_not_end_in_the_frames_measured_says_so
    out = StringIO.new
    result = game_set_up_until(165, 20, 165, 20).profile(out: out, frames: 1, settle: 0)

    refute_predicate result.power_on_pass, :finished?
    assert_match(/first pass after power-on did not end in the 1 frame measured/, out.string)
  end

  def test_the_report_says_how_many_breaks_the_first_pass_ran_through
    out = StringIO.new
    game_set_up_until(165, 20).profile(out: out, frames: 5, settle: 0)

    assert_match(/first pass after power-on ran through 1 break between pictures.*It ended \d+ lines before the next break/, out.string)
  end

  def test_how_many_lines_the_first_pass_had_to_spare_comes_back_as_data_too
    out = StringIO.new
    game_set_up_until(150).profile(format: :json, out: out, frames: 5, settle: 0)
    pass = JSON.parse(out.string)["power_on_pass"]

    assert_equal 0, pass["missed"]
    assert_includes 6..9, pass["ended_before"]
  end

  # Measured after the game has settled, the first pass the run sees began before it did.
  def test_a_run_that_settles_first_says_nothing_about_the_first_pass
    out = StringIO.new
    settled = game_set_up_until(150).profile(out: out, frames: 5, settle: 5)

    assert_nil settled.power_on_pass
    refute_match(/power-on/, out.string)
  end

  # What the setting up spent its time on, by name. A loop in setup that fills a list a push at a
  # time is named after the list, and the rest of the setting up has a name of its own, so neither
  # reads as code nothing knows about.
  def test_from_power_on_the_setting_up_and_its_fill_loops_are_named
    game = VBlank.build("PPOW", console: :gba, err: nil) do
      screen :bitmap
      held = list :held, capacity: 2000
      repeat(2000) { held.push 1 }
      x = 0
      repeat(2000) { x += 1 }
      game_loop {}
    end
    result = game.profile(out: StringIO.new, frames: 5, settle: 0)
    shares = result.lines.to_h { |line| [line.label, line.share] }

    assert_operator shares.fetch("filling list :held a push at a time, before the game loop"), :>, 20.0
    assert_operator shares.fetch("setting the game up, before the game loop"), :>, 10.0
    assert_operator result.unattributed, :<, 5.0, "what ran outside every named routine: #{shares.inspect}"
  end

  # A swap keeps the number each name had on that line, as Ruby does, so the build holds one copy.
  def test_the_profile_lists_the_variables_normal_ruby_needed
    rom = VBlank.build("HIDDEN", console: :gba, out: StringIO.new, err: StringIO.new) do
      a = 1
      b = 2
      target = nil
      game_loop do
        a, b = b, a
        target = a if pressed(:a)
        target = nil if target
      end
    end
    out = StringIO.new
    rom.profile(out: out, frames: 5)

    assert_includes out.string, "hidden variables: 2 (8 bytes)"
    assert_includes out.string, "a, b = b, a"
    assert_includes out.string, "target = nil"
    assert_includes out.string, "a number such as -1"
  end

  def test_the_profile_as_data_lists_the_hidden_variables
    rom = VBlank.build("HIDDEN", console: :gba, out: StringIO.new, err: StringIO.new) do
      a = 1
      b = 2
      game_loop do
        a, b = b, a
      end
    end
    out = StringIO.new
    rom.profile(format: :json, out: out, frames: 5)
    hidden = JSON.parse(out.string).fetch("hidden_variables")

    assert_equal [1, 4], [hidden["count"], hidden["bytes"]]
    assert_equal "copy", hidden["lines"].first["why"]
  end

  def test_a_game_needing_no_hidden_variable_lists_none
    out = StringIO.new
    lopsided_game.profile(out: out, frames: 5)

    refute_includes out.string, "hidden variables"
  end

  def test_an_unknown_format_says_so
    assert_raises(ArgumentError) { lopsided_game.profile(format: :sideways, out: StringIO.new) }
  end

  # Only the Super Nintendo's and the Genesis's profiles read a tape's frames one at a time.
  def test_a_tape_is_refused_in_plain_words
    tape = VBlank::Playthroughs::Tape.parse("vblank tape 1\nrecorded on: X 0x00000000\nstarts from: power-on\n")
    error = assert_raises(ArgumentError) { lopsided_game.profile(out: StringIO.new, tape: tape, frames: 1..2) }

    assert_match(/cannot play a tape/, error.message)
  end

  # --- holding a game in one scene ---

  # A game boots to its title and a held button will not get past one, because a menu reads
  # the press EDGE. So which screen gets measured has to be said rather than played to.
  private def scened_game
    VBlank.build("PSCN", console: :gba, code: "PSCN", maker: "01", out: nil, err: nil) do
      screen :bitmap
      clear_screen :black
      state = 0
      x = 0

      scene(:title) { x += 1 }
      scene(:playing) { call :the_work }
      func(:the_work) { repeat(2000) { x += 1 } }

      game_loop do
        state += 1 if pressed(:a) # a write, so that state is a number the game keeps
        call({ 0 => :title, 1 => :playing }, number: :state)
      end
    end
  end

  def test_naming_a_scene_measures_that_scene
    rom = scened_game
    booted = rom.profile(out: StringIO.new, frames: 10)
    playing = rom.profile(out: StringIO.new, frames: 10, scene: :playing)

    refute_includes booted.lines.map(&:name), :the_work,
                    "left alone the game sits on its title screen"
    assert_equal :the_work, playing.lines.first.name,
                 "named, it is held in the playing scene and that is what gets measured"
  end

  # Writing the scene once is not enough — a game left alone leaves the scene almost at once
  # (a snake with nobody steering dies in a few frames), and then the measuring is of the
  # screen it fell into, under the name of the one that was asked for. So it is held there.
  def test_a_scene_is_held_rather_than_merely_entered
    rom = VBlank.build("PHLD2", console: :gba, code: "PHL2", maker: "01", out: nil, err: nil) do
      screen :bitmap
      clear_screen :black
      state = 1
      x = 0

      scene(:busy) { call :the_work; state = 2 } # leaves immediately
      scene(:idle) { x += 1 }
      func(:the_work) { repeat(2000) { x += 1 } }

      game_loop do
        call({ 1 => :busy, 2 => :idle }, number: state)
      end
    end

    held = rom.profile(out: StringIO.new, frames: 10, scene: :busy)
    assert_equal :the_work, held.lines.first.name,
                 "a scene that switches away on its first frame is still what gets measured"
  end

  def test_a_scene_the_game_does_not_have_says_which_it_does
    error = assert_raises(ArgumentError) do
      scened_game.profile(out: StringIO.new, scene: :nowhere)
    end

    assert_match(/no scene called/, error.message)
    assert_match(/:title/, error.message)
  end

  # --- did the picture tear ---

  # The build says a game can tear, which is a fact about the screen it chose. Whether one
  # that can does is a race between the display's row and the game's, and only running it
  # settles that — so it is measured here rather than priced.
  #
  # The game paints the screen a column at a time, each too narrow for a row to be filled at
  # once, so it is slow by construction, and every row the display shows while it paints has a
  # seam in it. Rows filled whole stay ahead of the display down the screen and need not tear.
  def test_a_game_that_draws_more_than_fits_is_seen_to_tear
    heavy = VBlank.build("PTER", console: :gba, code: "PTER", maker: "01", out: nil, err: nil) do
      screen :bitmap
      x = 0
      game_loop do
        clear_screen :black
        80.times { |i| fill_rect i * 3, 0, 3, 160, :red }
        x += 1
      end
    end
    result = heavy.profile(out: StringIO.new, frames: 10)

    assert_predicate result.tearing, :torn?
    assert_operator result.tearing.worst, :>, 0, "and it says how many rows showed early"
  end

  def test_a_game_that_keeps_up_is_seen_not_to_tear
    light = VBlank.build("PTEL", console: :gba, code: "PTEL", maker: "01", out: nil, err: nil) do
      screen :bitmap
      x = 0
      game_loop { fill_rect 0, 0, 8, 8, :red; x += 1 }
    end
    result = light.profile(out: StringIO.new, frames: 10)

    refute_predicate result.tearing, :torn?
  end

  # "We did not look" must never read as "nothing was wrong", so a screen that cannot tear
  # reports nothing at all rather than a reassuring zero.
  def test_a_screen_that_cannot_tear_reports_nothing_rather_than_no_tear
    buffered = VBlank.build("PTEB", console: :gba, code: "PTEB", maker: "01", out: nil, err: nil) do
      screen :bitmap, tear_free: true
      x = 0
      game_loop { clear_screen :black; x += 1 }
    end
    out = StringIO.new
    result = buffered.profile(out: out, frames: 10)

    assert_nil result.tearing
    refute_match(/tore|held together/, out.string)
  end

  # --- a moment somebody played to ---

  # The work runs only once a variable is set, and nothing sets it. No held button reaches
  # this and no scene contains it — it is state, which is what a saved moment carries and a
  # booted scene does not.
  private def armed_game(bump = 1)
    VBlank.build("PSAV", console: :gba, code: "PSAV", maker: "01", out: nil, err: nil) do
      screen :bitmap
      clear_screen :black
      armed = 0
      x = 0
      func(:the_work) { repeat(2000) { x += bump } }
      game_loop do
        armed += 1 if pressed(:a) # a write, so that armed is a number the game keeps
        call :the_work if armed == 1
      end
    end
  end

  # Play to the moment — here by reaching in and arming it, which is what a player pressing
  # buttons would have done — and save it.
  private def moment_in(rom, dir, name: "moment.state")
    path = File.join(dir, name)
    rom_path = File.join(dir, "#{name}.gba")
    rom.write(rom_path)
    probe = VBlank::Diagnostics::Emulator.probe(rom_path)
    begin
      probe.step(12)
      probe.write32(rom.built.var_addresses[:armed], 1)
      probe.step(2)
      probe.save_state(path)
    ensure
      probe.close
    end
    path
  end

  def test_a_saved_moment_is_what_gets_measured
    Dir.mktmpdir do |dir|
      rom = armed_game
      booted = rom.profile(out: StringIO.new, frames: 10)
      resumed = rom.profile(out: StringIO.new, frames: 10, from: moment_in(rom, dir))

      refute_includes booted.lines.map(&:name), :the_work,
                      "nothing arms this game, so booting it measures a game doing nothing"
      assert_equal :the_work, resumed.lines.first.name,
                   "the saved moment carries the state that makes the work run"
    end
  end

  # The one that matters most. A state holds addresses, and a rebuild moves all of them. Read
  # one anyway and it still produces numbers — about whatever code moved into those addresses.
  # Measuring the wrong thing quietly is worse than refusing to measure.
  def test_a_moment_saved_from_another_build_is_refused
    Dir.mktmpdir do |dir|
      saved = moment_in(armed_game(1), dir)
      rebuilt = armed_game(2) # one number changed, and every address has moved

      error = assert_raises(ArgumentError) do
        rebuilt.profile(out: StringIO.new, frames: 10, from: saved)
      end

      assert_match(/different build/, error.message)
      assert_match(/save it again/, error.message, "...and says what to do about it")
    end
  end

  # ...and the other half of that, which is what keeps the guard from being a nuisance: a
  # build is deterministic, so re-running one costs nobody their saved moments. Only a real
  # change moves the addresses, which is exactly when a moment has stopped meaning anything.
  def test_rebuilding_the_same_game_keeps_a_saved_moment
    Dir.mktmpdir do |dir|
      saved = moment_in(armed_game(1), dir)
      again = armed_game(1) # the same source, built a second time

      result = again.profile(out: StringIO.new, frames: 10, from: saved)
      assert_equal :the_work, result.lines.first.name
    end
  end

  def test_a_moment_that_is_not_there_says_so
    error = assert_raises(ArgumentError) do
      armed_game.profile(out: StringIO.new, from: "/nowhere/boss.state")
    end

    assert_match(/no saved moment/, error.message)
  end

  # A saved moment already says which scene the game was in, so the two ways of reaching a
  # moment would be fighting each other.
  def test_asking_for_a_scene_and_a_moment_at_once_says_so
    Dir.mktmpdir do |dir|
      rom = armed_game
      error = assert_raises(ArgumentError) do
        rom.profile(out: StringIO.new, from: moment_in(rom, dir), scene: :playing)
      end

      assert_match(/not both/, error.message)
    end
  end

  # A profile without this is not reproducible: the same cartridge measured on its title
  # screen and in its boss fight are different numbers about different code, and nothing in
  # the numbers says which you are holding.
  def test_the_report_says_how_the_moment_was_reached
    Dir.mktmpdir do |dir|
      rom = armed_game
      out = StringIO.new
      rom.profile(out: out, frames: 10, from: moment_in(rom, dir))
      assert_match(/from the saved moment in moment\.state/, out.string)

      booted = StringIO.new
      rom.profile(out: booted, frames: 10)
      assert_match(/as the game boots/, booted.string)

      scened = StringIO.new
      scened_game.profile(out: scened, frames: 10, scene: :playing)
      assert_match(/held in the :playing scene/, scened.string)
    end
  end

  def test_how_the_moment_was_reached_comes_back_as_data_too
    Dir.mktmpdir do |dir|
      rom = armed_game
      out = StringIO.new
      rom.profile(format: :json, out: out, frames: 10, from: moment_in(rom, dir))

      reached = JSON.parse(out.string)["reached"]
      assert_equal "state", reached["how"]
      assert_match(/moment\.state/, reached["detail"])
    end
  end

  # Where an address goes when routines nest. The setting up before the game loop holds the loops
  # that fill a list, so one span can sit inside another and the narrowest that covers an address
  # takes it. A span leaves out its end; what no span covers is the console's own code below the
  # cartridge's memory and "somewhere else" above it; and the tally lists routines in the order
  # the counts first reached them.
  def test_a_routine_inside_another_takes_the_addresses_it_covers
    routines = { outer: 100...200, inner: 120...130, apart: 300...310 }
    counts = { 100 => 1, 125 => 2, 130 => 4, 199 => 8, 200 => 16, 305 => 32, 50 => 64, 0x0200_0000 => 128 }

    tally, outside = VBlank::Diagnostics::Profiler.tally_by_routine(counts, routines)

    assert_equal({ outer: 13, inner: 2, apart: 32 }, tally)
    assert_equal({ bios: 80, unmapped: 128 }, outside)
    assert_equal %i[outer inner apart], tally.keys
    assert_equal %i[bios unmapped], outside.keys
  end

  # A cartridge assembled straight from machine code has no record of where its routines
  # ended up, and they cannot be recovered from the bytes — a routine kept in the console's
  # quick memory was copied there at boot and runs nowhere near where it sits.
  def test_a_cartridge_that_does_not_know_how_it_was_built_says_so
    bare = VBlank::Cartridge::ROM.assemble("\x00\x00\x00\xEA".b, title: "BARE", code: "BARE", maker: "01")

    assert_raises(VBlank::ROMError) { bare.profile(out: StringIO.new) }
  end
end
