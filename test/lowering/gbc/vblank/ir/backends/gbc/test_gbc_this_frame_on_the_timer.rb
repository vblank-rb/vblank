# frozen_string_literal: true

require "test_helper"
require "this_frame_on_the_timer_game"

# `this_frame: true` on the timer in a Color cartridge: the request is stamped with the line the
# screen is on, and the first wake after it takes it up, as the interpreter is played to do.
class TestGBCThisFrameOnTheTimer < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  include ThisFrameOnTheTimerGame

  private def timer_console = :gbc
  private def long_turns = 20_000

  # The lines from the frame's blank of the screen's line 153, and of its first line.
  LINE_CYCLES = 912 # a screen line, at the double speed the Color runs a game at
  LINE_153 = 9
  FIRST_PICTURE_LINE = 10

  # A checked run whose cartridge has +bytes+ written over where +find+ first is in the routine
  # that stamps a call.
  class Patched < GBC::CheckedRun
    def initialize(find, bytes)
      super()
      @find = find.pack("C*")
      @bytes = bytes.pack("C*")
    end

    def build(program)
      rom = super
      from = rom.built.code.fetch("rt_timer_call_made").address
      at = rom.buffer.byteslice(from, 120).b.index(@find.b) or raise "the routine does not hold #{@find.bytes}"
      rom.buffer[from + at, @bytes.bytesize] = @bytes
      rom
    end
  end

  # A checked run that takes each call to be made +off+ frames from where the console made it.
  class Moved < GBC::CheckedRun
    def initialize(off)
      super()
      @off = off
    end

    private

    def call_moment(frames) = frames + @off
  end

  # `sub a, 144`, the lines of the blank taken off; `add a, 10`, the blank's lines put on; and
  # `cp a, 1`, the mode that says a line that reads 0 is line 153.
  TAKE_OFF_BLANK = [0xD6, 144].freeze
  PUT_ON_BLANK = [0xC6, 10].freeze
  MODE_IS_BLANK = [0xFE, 1].freeze

  private def assert_disagrees(run, program, frames: 30, with: /was stamped/)
    error = assert_raises(GBC::CheckedRun::Disagreement) { run.run(program, frames: frames) }
    assert_match(with, error.message)
  end

  # Calls at places all through the frame: in the blank, on the picture's lines, and on line 153,
  # which reads as line 0 for most of its length.
  private def many_calls_game
    target = timer_console
    console = VBlank::Console.described(target)
    rate = Rational(console.cycles_a_second, console.cycles_a_frame) * Rational(30, 7)
    chime = VBlank::Audio::Score.new(
      tempo: 125, ticks_per_beat: 24, length: 2, plays_once: true,
      parts: [VBlank::Audio::Score::Part.new(plays: :noise, notes: [VBlank::Audio::Score::Note.new(at: 0, key: :A5, length: 1)])]
    )
    VBlank.game("MANY CALLS", consoles: [target]) do
      enable_sound
      sound_driver interrupts_per_second: rate, effects_at_once: 1
      sfx = sound_effects :sfx, { chime: chime }
      busy = var(:busy, 0)
      game_loop do
        repeat(12) do
          sfx.play :chime, this_frame: true
          repeat(340) { busy += 1 }
        end
        wait_vblank
      end
    end.program(console: target)
  end

  def test_calls_all_through_the_frame_are_heard_as_the_interpreter_hears_them
    run = GBC::CheckedRun.new
    run.run(many_calls_game, frames: 60)
    lines = run.sound_calls_stamped.map(&:line)

    assert lines.any? { |line| line < FIRST_PICTURE_LINE }, "no call was made in the blank"
    assert lines.any? { |line| line >= FIRST_PICTURE_LINE }, "no call was made on a line of the picture"
    assert_includes lines, LINE_153, "no call was made on line 153"
  end

  def test_the_mode_is_read_only_where_the_counter_reads_nought
    run = GBC::CheckedRun.new
    run.run(many_calls_game, frames: 60)

    nought, counted = run.sound_calls_stamped.partition { |stamp| [LINE_153, FIRST_PICTURE_LINE].include?(stamp.line) }
    assert counted.all? { |stamp| stamp.ly.positive? && stamp.stat.nil? }, "the counter alone places these"
    assert nought.all? { |stamp| stamp.ly.zero? && stamp.stat }, "where it read nought, the mode was read too"
  end

  # The line a call is held to is the one the counter itself read, which the emulator saw in the
  # processor: where it read nought, the mode read after it says line 0 or 153.
  def test_a_stamp_is_held_to_the_one_line_the_counter_read
    line = ->(ly, stat) { GBC::SoundLog::CallStamp.new(read_at: 0, ly: ly, stat: stat, frame: 0, line: 0).line_read }

    assert_equal 10, line.call(0, 0x82)  # line 0, the screen being set up for it
    assert_equal 9, line.call(0, 0x81)   # nought read on 153, still the blank
    assert_equal 9, line.call(153, nil)
    assert_equal 0, line.call(144, nil)  # the blank's first line
    assert_equal 56, line.call(46, nil)
  end

  # A game whose blank is taken late in every frame, as one with a recording and bent rows: its
  # blanks cannot place a line to better than the lateness.
  def test_a_call_in_a_game_whose_blanks_are_all_late_is_held_to_the_line_read
    said = begin
      GBC::CheckedRun.new.run(late_blank_game, frames: 30)
      ""
    rescue VBlank::IR::Backends::RunComparison::Disagreement => e
      e.message
    end

    refute_match(/stamped as made on line/, said)
  end

  def test_a_call_in_the_blank_stamped_a_line_late_or_early_is_refused
    [144 - 1, 144 + 1].each do |lines|
      assert_disagrees(Patched.new(TAKE_OFF_BLANK, [0xD6, lines]), many_calls_game, frames: 60)
    end
  end

  def test_a_call_on_the_picture_stamped_a_line_late_or_early_is_refused
    [10 - 1, 10 + 1].each do |lines|
      assert_disagrees(Patched.new(PUT_ON_BLANK, [0xC6, lines]), many_calls_game, frames: 60)
    end
  end

  def test_line_153_taken_for_line_nought_is_refused
    assert_disagrees(Patched.new(MODE_IS_BLANK, [0xFE, 4]), many_calls_game, frames: 60)
  end

  # No program can be heard by a wake that has run, so the interpreter is moved instead: where it
  # takes a call to be made a wake later than the console made it, the console heard it too soon.
  def test_a_request_heard_by_the_wake_before_the_call_is_refused
    assert_disagrees(Moved.new(Rational(7, 30)), this_frame_game(wakes: Rational(30, 7), turns: long_turns, song: false),
                     with: /wake \d+|sound log/)
  end

  # A row part way down the call's own line is after the call, which is at that line's start,
  # whichever of the two the pass sends first; a row on a later line stays after it too. With the
  # last request alone heard, the one taken for the later shows.
  def test_a_row_on_or_after_the_calls_line_is_after_the_call
    run = GBC::CheckedRun.new
    run.run(mixed_game(%i[now], wakes: 1, turns: 200), frames: 12)
    line = run.sound_calls_stamped.first.line

    [line + Rational(1, 2), line, line + 20].each do |row|
      [%i[bell_at_row now], %i[now bell_at_row]].each do |asks|
        game = mixed_game(asks, wakes: 1, turns: 200, row: row, keeps_last_request: true)
        assert GBC::CheckedRun.new.run(game, frames: 12), "#{asks.inspect} at row #{row}"
      end
    end
  end

  # A call reads the line the screen is on with the rows' interrupt let in just before, so a bent
  # row beside a call is drawn on its line.
  def test_a_call_does_not_draw_a_bent_row_late
    [[:chime, false], [:song, false], [:chime, true], [:song, true]].each do |what, volume|
      [0, 100, 200].each do |turns|
        assert GBC::CheckedRun.new.run(bent_game(what, turns, volume: volume), frames: 40), "#{what} #{volume} after #{turns} turns"
      end
    end
  end

  # The same beside a status bar that covers sprites, whose line has an interrupt of its own, with
  # the volume changed by the same pass. A call holds off no line's interrupt while it lists,
  # stamps and publishes.
  def test_a_call_beside_a_covering_bar_does_not_draw_a_bent_row_late
    %i[chime song].each do |what|
      0.step(300, 25) do |turns|
        game = bent_game(what, turns, volume: true, bar: true, wakes: 2)
        assert GBC::CheckedRun.new.run(game, frames: 30), "#{what} after #{turns} turns"
      end
    end
  end

  # Each call can send the music volume as well as what it asks for, and a wake a long way off
  # must keep every one.
  def test_calls_that_each_change_the_volume_are_all_kept
    assert GBC::CheckedRun.new.run(volume_calls_game(4, 20), frames: 40)
    assert GBC::CheckedRun.new.run(volume_calls_game(8, 30), frames: 40)
  end

  # A call takes what its pass asked for before it without going through it, so a long list does
  # not hold interrupts off for longer.
  def test_a_call_costs_no_more_with_many_requests_waiting
    costs = [0, 60].map { |plain| cycles_between_calls(waiting_game(plain)) }

    assert_operator costs.last, :<, costs.first * 2, "cycles between two calls, none and sixty waiting: #{costs.inspect}"
  end

  # A row still to come on a later line is heard after the call's requests, so it is moved behind
  # them, in one copy of them however many there are.
  def test_a_call_with_a_row_waiting_moves_the_list_once
    costs = [0, 60].map { |plain| cycles_between_calls(waiting_game(plain, row: 150)) }

    assert_operator costs.last - costs.first, :<, 60 * 4 * LINE_CYCLES / 10, "cycles between two calls, none and sixty waiting: #{costs.inspect}"
    assert GBC::CheckedRun.new.run(waiting_game(10, row: 150), frames: 24)
  end

  private def cycles_between_calls(game)
    run = GBC::CheckedRun.new
    run.run(game, frames: 24)
    first, second = run.sound_arrivals.select { |arrival| arrival.kind == :call_now }
    second.cycle - first.cycle
  end

  private def noise_effect(key)
    VBlank::Audio::Score.new(tempo: 125, ticks_per_beat: 24, length: 2, plays_once: true,
                             parts: [VBlank::Audio::Score::Part.new(plays: :noise, notes: [VBlank::Audio::Score::Note.new(at: 0, key: key, length: 1)])])
  end

  private def frame_rate
    console = VBlank::Console.described(:gbc)
    Rational(console.cycles_a_second, console.cycles_a_frame)
  end

  # A game that bends its background's rows and makes a call every other pass, +turns+ of work in.
  private def bent_game(what, turns, volume: false, bar: false, wakes: 1)
    rate = frame_rate * wakes
    chime = noise_effect(:A5)
    VBlank.game("BENT CALLS", consoles: %i[gbc]) do
      screen :tiled
      image(:stripe, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :stripe
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      water.scroll_each_row { |row| row & 7 }
      cover = status_bar :cover, tiles: :stripes, map: ["#" * 20] * 2, top: 128 if bar
      enable_sound
      sound_driver interrupts_per_second: rate
      song(:tune) { voice(:lead) { |v| 8.times { v.note :C5, :eighth } } }
      sfx = sound_effects :sfx, { chime: chime }
      count = var(:count, 0)
      busy = var(:busy, 0)
      cover.covers_sprites = true if bar
      game_loop do
        if count & 1 == 1
          repeat(turns) { busy += 1 } if turns.positive?
          music_volume 100 if volume
          sfx.play :chime, this_frame: true if what == :chime
          play_song :tune, this_frame: true if what == :song
        end
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  private def volume_calls_game(calls, rate)
    chime = noise_effect(:A5)
    VBlank.game("VOLUME CALLS", consoles: %i[gbc]) do
      enable_sound
      sound_driver interrupts_per_second: rate
      song(:tune) { voice(:lead) { |v| 8.times { v.note :C5, :eighth } } }
      sfx = sound_effects :sfx, { chime: chime }
      play_song :tune
      game_loop do
        calls.times do |i|
          music_volume(((i & 1) * 50) + 10 + i)
          sfx.play :chime, this_frame: true
        end
        wait_vblank
      end
    end.program(console: :gbc)
  end

  private def late_blank_game
    chime = noise_effect(:A5)
    rate = frame_rate * Rational(30, 7)
    VBlank.game("LATE BLANKS", consoles: %i[gbc]) do
      screen :tiled
      image(:stripe, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :stripe
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      bar = status_bar :bar, tiles: :stripes, map: ["#" * 20] * 2, top: 128
      water.scroll_each_row { |row| row & 7 }
      enable_sound
      sound_driver interrupts_per_second: rate
      sfx = sound_effects :sfx, { chime: chime }
      hum = sample :hum, pcm: ([80] * 16 + [-80] * 16) * 40
      count = var(:count, 0)
      bar.covers_sprites = true
      game_loop do
        hum.play(loop: true) if count == 0
        sfx.play :chime, this_frame: true if count & 1 == 1 && count > 4
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  private def waiting_game(plain, row: nil)
    rate = frame_rate
    chime = noise_effect(:A5)
    bell = noise_effect(:C5)
    VBlank.game("WAITING", consoles: %i[gbc]) do
      enable_sound
      sound_driver interrupts_per_second: rate, effects_at_once: 1
      sfx = sound_effects :sfx, { chime: chime, bell: bell }
      count = var(:count, 0)
      game_loop do
        if count & 7 == 5
          sfx.play :chime, sent_after_rows: row if row
          repeat(plain) { sfx.play :chime } if plain.positive?
          sfx.play :bell, this_frame: true
          sfx.play :bell, this_frame: true
        end
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # Two requests sent at rows, in the order +rows+ names them, and then a call, in every eighth
  # pass. The rows are on lines after the call's, so both are heard after what the call asks, and
  # the earlier row first.
  private def two_rows_game(rows, call:, wakes:)
    rate = frame_rate * wakes
    chime, bell, gong = %i[A5 C5 E5].map { |key| noise_effect(key) }
    VBlank.game("TWO ROWS", consoles: %i[gbc]) do
      enable_sound
      sound_driver interrupts_per_second: rate
      song(:tune) { voice(:lead) { |v| 8.times { v.note :C5, :eighth } } }
      sfx = sound_effects :sfx, { chime: chime, bell: bell, gong: gong }
      count = var(:count, 0)
      game_loop do
        if count & 7 == 5
          rows.each do |row|
            sfx.play :bell, sent_after_rows: row if row == 100
            sfx.play :gong, sent_after_rows: row if row == 140
          end
          sfx.play :chime, this_frame: true if call == :effect
          play_song :tune, this_frame: true if call == :song
        end
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  def test_two_rows_waiting_keep_their_order_past_a_call
    [[100, 140], [140, 100]].each do |rows|
      %i[effect song].each do |call|
        [1, Rational(30, 7)].each do |wakes|
          game = two_rows_game(rows, call: call, wakes: wakes)
          assert GBC::CheckedRun.new.run(game, frames: 30), "rows #{rows}, #{call}, #{wakes} wakes a frame"
        end
      end
    end
  end

  # A game whose sound clock changes, +changes+ naming the pass of each change, and which starts a
  # song or plays an effect `this_frame: true` at pass +call+.
  private def clock_changing_game(what, call:, changes:, wakes:)
    rate = frame_rate * wakes
    chime = noise_effect(:A5)
    VBlank.game("CLOCK CALLS", consoles: %i[gbc]) do
      enable_sound
      sound_driver interrupts_per_second: rate
      song(:tune) do
        tempo 150
        voice(:lead) { |v| 8.times { v.note :C5, :eighth } }
      end
      sfx = sound_effects :sfx, { chime: chime }
      count = var(:count, 0)
      game_loop do
        changes.each { |pass, to| sound_driver_clock(to) if count == pass }
        play_song :tune, this_frame: true if what == :song && count == call
        sfx.play :chime, this_frame: true if what == :effect && count == call
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # A request of a game that changes its clock waits on the list for the next wake, the frame's
  # pace's or the timer's, so a call is stamped where it is made on either: before the change to the
  # timer, and after the change back.
  def test_a_call_in_a_game_that_changes_its_clock_is_heard_as_the_interpreter_hears_it
    # A song carried across a change to the timer is played a wake apart by the cartridge and the
    # interpreter, asked for plainly or not, which is a fault of its own: so a song is asked for
    # here only where the clock has changed back.
    before = [[{ 20 => :timer }, 5, %i[effect]], [{ 20 => :timer }, 9, %i[effect]]]
    after = [[{ 2 => :timer, 12 => :frames }, 17, %i[song effect]]]
    [1, 2, Rational(30, 7)].each do |wakes|
      (before + after).each do |changes, call, kinds|
        kinds.each do |what|
          game = clock_changing_game(what, call: call, changes: changes, wakes: wakes)
          assert GBC::CheckedRun.new.run(game, frames: 40), "#{what} at #{call}, #{wakes} wakes a frame, #{changes}"
        end
      end
    end
  end

  # A checked run that answers whether its cartridge holds a routine.
  class Built < GBC::CheckedRun
    def holds?(program, routine)
      build(program).built.code.key?(routine)
    end
  end

  # What a game does not name it does not carry: the routine that stamps a call is in the program
  # of a game that names `this_frame:` alone.
  def test_only_a_game_that_names_this_frame_carries_the_stamping
    carried = ->(program) { Built.new.holds?(program, "rt_timer_call_made") }

    assert carried.(this_frame_game(wakes: 1))
    refute carried.(plain_game)
  end

  private def plain_game
    target = timer_console
    VBlank.game("PLAIN", consoles: [target]) do
      enable_sound
      sound_driver interrupts_per_second: 120
      song(:tune) { voice(:lead) { |v| v.note :C5, :eighth } }
      game_loop { play_song :tune, sent_after_rows: 3 }
    end.program(console: target)
  end
end
