# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "tmpdir"

# On a sound driver's timer, the game's own beep, noise, wave and stop_wave are heard at the
# blank that ends the pass which asked for them (Reference::SoundProgram#play_own_sound_before).
# These hold an Advance cartridge's writes to the sound chip to that blank, on the console's own
# clock (GBA::WakeMoments).
class TestGBAOwnSoundPassEnd < Minitest::Test
  GBA = VBlank::IR::Backends::GBA
  Hardware = VBlank::Console::Hardware
  Console = VBlank::Console::ADVANCE
  FRAMES = 40

  # A game on a driver's timer, +tune+ played as it starts (a game with no song or sound effect
  # has no sound program, so no timer). The block is the DSL that goes in the builder, given the
  # pass count and the list of songs.
  private def game(tune: SoundMomentsGame.tune, &body)
    VBlank.build("GBAOWN", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 420
      define_sound :ping, frequency: 1500, duty: :half, decay: :none, volume: 15
      music = songs :music, [tune, tune]
      music.play 0
      instance_exec(music, &body)
    end
  end

  # +body+ in a game loop that counts its passes, after +turns+ of work, so a sound asked for is
  # asked for well after the blank that started the pass.
  private def loop_game(turns: 300, **options, &body)
    game(**options) do |_music|
      count = 0
      work = 0
      started = 0
      game_loop do
        started = started + 1
        repeat(turns) { work = work + 1 }
        instance_exec(count, &body)
        count = count + 1
        wait_vblank
      end
    end
  end

  # The writes a `beep :ping` makes, struck in frame +frame+.
  private def ping_writes(frame:)
    writes = VBlank::IR::Backends::GameBoySound.beep_writes(frequency: 1500, duty: :half, decay: :none, volume: 15)
    GBA::SoundRegisters.at_addresses(writes).map { |address, value| GBA::WakeMoments::OwnWrite.new(frame, address, value) }
  end

  private def moments_of(built, frames_a_pass: nil, program: built.source_program)
    interpreter = VBlank::IR::Backends::Reference.new
    interpreter.frames_each_pass { |pass| frames_a_pass.fetch(pass - 1, frames_a_pass.last) } if frames_a_pass
    player = interpreter.run(program, frames: FRAMES)
    clock = GBA::SoundClock.play(built, frames: FRAMES)
    [GBA::WakeMoments.new(clock, player.sound_timeline, player.timed_audio, Console), player]
  end

  # How many frames each pass of the cartridge's game loop took, by the count it moves as each
  # starts.
  private def frames_each_pass_of(built)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "passes.gba")
      built.write(path)
      core = RubyGBAEmulator::Core.new(path)
      at = built.built.var_addresses.fetch(:started)
      moved = []
      seen = core.bus_read32(at)
      (1..FRAMES).each do |frame|
        core.run_frame
        now = core.bus_read32(at)
        moved << frame if now != seen
        seen = now
      end
      [moved.first - 1] + moved.each_cons(2).map { |from, to| to - from }
    ensure
      core&.destroy
    end
  end

  private def assert_struck_at_pass_ends(built, at_least: 1, **played)
    moments, player = moments_of(built, **played)
    heard = player.timed_audio.count { |timed| GBA::WakeMoments::OWN_SOUND_KINDS.include?(timed.entry.first) }

    assert_operator heard, :>=, at_least, "the interpreter hears the game's own sounds"
    assert_nil moments.own_sound_difference
    assert_nil moments.voice_write_difference
    assert_nil moments.timing_difference
  end

  def test_a_beep_asked_for_after_work_is_struck_at_the_blank_ending_its_pass
    assert_struck_at_pass_ends(loop_game { |count| beep :ping if count == 4 })
  end

  # Only the last of a pass's sounds on a voice can be heard, so it is the one written.
  def test_the_last_beep_asked_in_a_pass_is_the_one_struck
    built = game do |_music|
      count = 0
      define_sound :pong, frequency: 700, duty: :half
      game_loop do
        if count == 4
          repeat(39) { beep :ping }
          beep :pong
          noise :hit
        end
        count = count + 1
        wait_vblank
      end
    end
    assert_struck_at_pass_ends(built, at_least: 41)
    beeps = GBA::SoundClock.play(built, frames: FRAMES).writes.select { |write| write.address == Hardware::REG_SOUND2CNT_H }

    assert_equal 1, beeps.size
  end

  # Many sounds in one pass, then long work: the voice's last is struck at the blank ending the
  # pass, over the song's notes, and none of the earlier ones in the middle of it.
  def test_the_last_beep_and_noise_of_a_long_pass_are_struck_at_its_blank_beside_a_song
    built = loop_game(turns: 0, tune: SoundMomentsGame.long_two_part_tune) do |count|
      if count == 3
        beep :ping
        repeat(32) { noise :hit }
        repeat(20_000) { count = count + 0 }
      end
    end
    took = frames_each_pass_of(built)

    assert_struck_at_pass_ends(built, at_least: 33, frames_a_pass: took)
  end

  def test_a_noise_a_wave_and_its_stop_are_struck_in_the_order_asked
    assert_struck_at_pass_ends(loop_game { |count|
      noise :hit if count == 4
      wave :sine, 440 if count == 6
      stop_wave if count == 6
      stop_wave if count == 8
      wave :sine, 440 if count == 8
      beep :ping if count == 10
      stop_wave if count == 10
    }, at_least: 6)
  end

  def test_a_beep_beside_a_song_that_leaves_its_voice_alone
    assert_struck_at_pass_ends(loop_game { |count| beep :ping if count == 4 })
  end

  def test_a_beep_beside_a_song_that_uses_its_voice
    assert_struck_at_pass_ends(loop_game(tune: SoundMomentsGame.long_two_part_tune) { |count| beep :ping if count == 4 })
  end

  def test_beeps_in_two_passes_running_are_struck_at_their_own_blanks
    assert_struck_at_pass_ends(loop_game { |count|
      beep :ping if count == 4
      beep :ping if count == 5
    }, at_least: 2)
  end

  def test_a_beep_in_a_pass_three_frames_long_is_struck_at_the_blank_ending_it
    built = loop_game(turns: three_frame_turns) { |count| beep :ping if count == 3 }
    took = frames_each_pass_of(built)
    assert_includes 3..4, took.take(5).sum.fdiv(5).round, "a pass takes about three frames"
    assert_struck_at_pass_ends(built, frames_a_pass: took)
  end

  # The cartridge held to a pass a frame longer than it took: the blank the check expects is one
  # later, and the sound struck where the cartridge struck it is refused.
  def test_a_beep_struck_a_blank_early_is_refused
    built = loop_game { |count| beep :ping if count == 4 }
    took = frames_each_pass_of(built)
    moments, = moments_of(built, frames_a_pass: took.dup.tap { |passes| passes[0] += 1 })

    assert_match(/own sound/, moments.own_sound_difference.to_s)
  end

  def test_a_beep_before_the_game_loop_is_struck_with_the_first_pass
    built = game do |_music|
      count = 0
      beep :ping
      game_loop do
        count = count + 1
        wait_vblank
      end
    end
    assert_struck_at_pass_ends(built)
  end

  # The interpreter's run stops at the halt where the console's song plays on, so only the game's
  # own sound is held to it here.
  def test_a_beep_in_the_pass_a_game_halts_in_is_struck
    built = loop_game { |count|
      beep :ping if count == 4
      halt if count == 4
    }
    moments, = moments_of(built)

    assert_nil moments.own_sound_difference
  end

  # A game that never waits for a blank has none to strike a held sound at, so its cartridge
  # writes the beep where the game makes it.
  def test_a_beep_in_a_game_that_never_waits_is_written
    built = game do |_music|
      beep :ping
      halt
    end
    Dir.mktmpdir do |dir|
      path = File.join(dir, "halts.gba")
      built.write(path)
      core = RubyGBAEmulator::Core.new(path)
      core.watch(VBlank::Console::Hardware::REG_SOUND2CNT_H, true)
      3.times { core.run_frame }
      assert(core.take_changes.any? { |change| change[:now].anybits?(GBA::SoundClock::TRIGGER_BIT) })
    ensure
      core&.destroy
    end
  end

  # A timer of the game's own ticks by the console's clock, a fraction of a frame from where the
  # interpreter puts it, so a handler's beeps are held to the cartridge's own ticks. The block is
  # the handler, and each of its beeps is struck +blanks_on+ blanks after the first one past the
  # tick.
  private def assert_handler_beeps_struck(blanks_on:, &handler)
    built = game do |_music|
      count = 0
      tick = timer :tick, per_second: 7
      tick.on_tick { instance_exec(&handler) }
      game_loop do
        count = count + 1
        wait_vblank
      end
    end
    clock = GBA::SoundClock.play(built, frames: FRAMES)
    blanks = clock.raises.select { |raised| raised.kind == :vblank }.map(&:cycle)
    ticks = clock.raises.select { |raised| raised.kind == :timer0 }.map(&:cycle)
    struck = clock.writes.select { |write| write.address == Hardware::REG_SOUND2CNT_H }
    wanted = ticks.filter_map { |tick| blanks[blanks.bsearch_index { |blank| blank > tick }.to_i + blanks_on] if tick < blanks.last }
    made = struck.map { |write| blanks.reverse_each.find { |blank| blank <= write.cycle } }

    assert_operator made.size, :>=, 3, "the timer ticks"
    assert_equal wanted.first(made.size), made
  end

  # Struck at the blank that ends the pass the timer ticked in.
  def test_a_beep_from_a_timer_handler_is_struck_at_the_blank_ending_the_pass_it_ticks_in
    assert_handler_beeps_struck(blanks_on: 0) { beep :ping }
  end

  # A handler that waits runs as the game wakes from that blank, and the interpreter hears what
  # it asks then, so it is written at the call rather than held for the next blank.
  def test_a_beep_from_a_handler_that_waits_after_it_is_written_at_the_call
    assert_handler_beeps_struck(blanks_on: 0) do
      beep :ping
      wait_vblank
    end
  end

  def test_a_beep_from_a_handler_after_its_own_wait_is_written_at_the_call
    assert_handler_beeps_struck(blanks_on: 1) do
      wait_vblank
      beep :ping
    end
  end

  # A second timer's handler ticks while the first sleeps in a wait of its own: what it asks is
  # part of the pass under way, not written where it interrupts.
  def test_a_beep_from_a_plain_handler_while_another_handler_waits_is_struck_at_a_blank
    built = game do |_music|
      count = 0
      waits = timer :waits, per_second: 7
      plain = timer :plain, per_second: 20
      waits.on_tick { repeat(6) { wait_vblank } }
      plain.on_tick { beep :ping }
      game_loop do
        count = count + 1
        wait_vblank
      end
    end
    clock = GBA::SoundClock.play(built, frames: FRAMES)
    blanks = clock.raises.select { |raised| raised.kind == :vblank }.map(&:cycle)
    late = clock.writes.select { |write| write.address == Hardware::REG_SOUND2CNT_H }.filter_map do |write|
      after = write.cycle - blanks.reverse_each.find { |blank| blank <= write.cycle }
      after / Console.cycles_a_line if after > 4 * Console.cycles_a_line
    end

    assert_empty late, "lines past the blank"
  end

  # A pass that ends just before the blank is publishing as the blank comes. Its sounds are one
  # pass's, so they are struck at one blank: tried at each turn of work around the one where the
  # strike moves on to the next blank.
  def test_a_passs_sounds_are_never_split_over_two_blanks
    early, late = 1000, 60_000
    first = last_strike_blank(early)
    while late - early > 1
      middle = (early + late) / 2
      last_strike_blank(middle) == first ? early = middle : late = middle
    end
    split = (early - 25..early + 8).reject { |turns| strike_blanks(turns).uniq.size == 1 }

    assert_empty split, "turns of work that split a pass's sounds over two blanks"
  end

  private def strike_blanks(turns)
    built = game do |_music|
      count = 0
      work = 0
      game_loop do
        if count == 6
          repeat(turns) { work = work + 1 }
          beep :ping
          noise :hit
          wave :sine, 440
        end
        count = count + 1
        wait_vblank
      end
    end
    clock = GBA::SoundClock.play(built, frames: 14)
    blanks = clock.raises.select { |raised| raised.kind == :vblank }.map(&:cycle)
    started = [Hardware::REG_SOUND2CNT_H, Hardware::REG_SOUND4CNT_H, Hardware::REG_SOUND3CNT_X]
    clock.writes.filter_map do |write|
      next unless started.include?(write.address) && write.value.anybits?(GBA::SoundClock::TRIGGER_BIT)

      blanks.rindex { |blank| blank <= write.cycle }
    end
  end

  private def last_strike_blank(turns) = strike_blanks(turns).max

  # A wake of the driver's clock due a few cycles before the blank can still be waiting when the
  # blank's interrupt comes. It plays first and the blank's sounds are struck after it, so a
  # beep stays over the note of a song on its voice, as the interpreter has it.
  def test_a_wake_due_just_before_the_blank_plays_before_the_blanks_beep
    two = SoundMomentsGame.long_two_part_tune
    built = VBlank.build("GBAOWNEARLY", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: Rational(16_777_216, 280_896 - 16)
      define_sound :ping, frequency: 1500, duty: :half, decay: :none, volume: 15
      music = songs :music, [two]
      music.play 0
      count = 0
      game_loop do
        beep :ping if count >= 1
        count = count + 1
        wait_vblank
      end
    end

    assert_struck_at_pass_ends(built, at_least: 10)
  end

  # A push onto a full list stops the game part way through a pass. What that pass asked for is
  # struck at the next blank, as a halt's is.
  def test_a_beep_in_the_pass_a_full_list_stops_is_struck
    built = game do |_music|
      count = 0
      items = list(:items, capacity: 2)
      game_loop do
        if count == 5
          beep :ping
          repeat(3) { items.push 1 }
        end
        count = count + 1
        wait_vblank
      end
    end
    clock = GBA::SoundClock.play(built, frames: FRAMES)

    assert_equal 1, clock.writes.count { |write| write.address == Hardware::REG_SOUND2CNT_H && write.value.anybits?(GBA::SoundClock::TRIGGER_BIT) }
  end

  # A right game whose every pass beeps is held alike wherever the run happens to end.
  def test_a_run_ending_anywhere_after_a_beep_every_pass_is_held_alike
    built = loop_game { |_count| beep :ping }
    [23, 24, 30, 40, 41].each do |frames|
      interpreter = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: frames)
      moments = GBA::WakeMoments.new(GBA::SoundClock.play(built, frames: frames), interpreter.sound_timeline,
                                     interpreter.timed_audio, Console)

      assert_nil moments.own_sound_difference, "over #{frames} frames"
    end
  end

  # ### What the check refuses
  #
  # A recording of a right cartridge is altered as a wrong one would write, and the check has to
  # say so.
  Recording = Data.define(:arrivals, :raises, :writes, :clock_raise_kind)

  private def recorded
    @recorded ||= begin
      built = loop_game do |count|
        beep :ping if count == 4
        noise :hit if count == 6
        beep :ping if count == 8
      end
      player = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: FRAMES)
      [GBA::SoundClock.play(built, frames: FRAMES), player]
    end
  end

  private def difference_of(arrivals: nil, writes: nil)
    clock, player = recorded
    altered = Recording.new(arrivals || clock.arrivals, clock.raises, writes || clock.writes, clock.clock_raise_kind)
    GBA::WakeMoments.new(altered, player.sound_timeline, player.timed_audio, Console).own_sound_difference
  end

  # The strike of the first beep, and everything written inside it, moved +lines+ lines later.
  private def strike_late_by(lines)
    clock, = recorded
    moved = strike_moved(clock, clock.writes.find { |each| each.address == Hardware::REG_SOUND2CNT_H }, lines)
    difference_of(arrivals: moved.arrivals, writes: moved.writes)
  end

  def test_the_recording_the_refusals_alter_is_held_alike
    assert_nil difference_of
  end

  def test_a_strike_a_line_after_its_blanks_interrupt_is_refused
    assert_match(/outside a blank's interrupt/, strike_late_by(1).to_s)
  end

  def test_a_strike_a_hundred_lines_late_is_refused
    assert_match(/outside a blank's interrupt/, strike_late_by(100).to_s)
  end

  def test_a_strike_a_frame_less_two_lines_late_is_refused
    assert_match(/own sound/, strike_late_by(226).to_s)
  end

  def test_a_last_strike_that_is_missing_is_refused
    clock, = recorded
    last = clock.writes.rindex { |write| write.address == Hardware::REG_SOUND2CNT_H }

    assert_match(/cartridge none/, difference_of(writes: clock.writes.reject.with_index { |_, at| at == last }).to_s)
  end

  # A run that ends soon after its last strike still misses it.
  def test_a_strike_missing_in_the_last_frame_of_a_run_is_refused
    built = loop_game { |count| beep :ping if count >= 20 }
    interpreter = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: 24)
    clock = GBA::SoundClock.play(built, frames: 24)
    last = clock.writes.rindex { |write| write.address == Hardware::REG_SOUND2CNT_H }
    altered = Recording.new(clock.arrivals, clock.raises, clock.writes.reject.with_index { |_, at| at == last },
                            clock.clock_raise_kind)
    moments = GBA::WakeMoments.new(altered, interpreter.sound_timeline, interpreter.timed_audio, Console)

    assert_match(/cartridge none/, moments.own_sound_difference.to_s)
  end

  # The recording with the strike that made +write+, and everything written inside it, +lines+
  # lines later.
  private def strike_moved(clock, write, lines)
    from = clock.arrivals.reverse_each.find { |arrival| arrival.kind == :own_sounds && arrival.cycle <= write.cycle }
    to = clock.arrivals.find { |arrival| arrival.kind == :own_sounds_returns && arrival.cycle >= write.cycle }
    span = from.cycle..to.cycle
    moved = ->(each) { span.cover?(each.cycle) ? each.with(cycle: each.cycle + (lines * Console.cycles_a_line)) : each }
    arrivals = clock.arrivals.map { |each| %i[own_sounds own_sounds_returns].include?(each.kind) ? moved.(each) : each }
    Recording.new(arrivals.sort_by(&:cycle), clock.raises, clock.writes.map(&moved), clock.clock_raise_kind)
  end

  # A wake on the blank plays after the blank's strike, so the song's note comes over a beep. A
  # beep struck after that wake is over the note instead.
  def test_a_beep_struck_after_the_wake_on_its_blank_is_refused
    two = SoundMomentsGame.long_two_part_tune
    built = VBlank.build("GBAOWNWAKE", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: Rational(16_777_216, 280_896)
      define_sound :ping, frequency: 1500, duty: :half, decay: :none, volume: 15
      music = songs :music, [two]
      music.play 0
      count = 0
      game_loop do
        beep :ping if count == 5
        count = count + 1
        wait_vblank
      end
    end
    player = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: 16)
    clock = GBA::SoundClock.play(built, frames: 16)
    ping = ping_writes(frame: 0).last.value
    write = clock.writes.find { |each| each.address == Hardware::REG_SOUND2CNT_H && each.value == ping }
    strike = clock.arrivals.reverse_each.find { |arrival| arrival.kind == :own_sounds && arrival.cycle <= write.cycle }
    wake_done = clock.arrivals.find { |arrival| arrival.kind == :wake_returns && arrival.cycle >= write.cycle }
    left = clock.arrivals.find { |arrival| arrival.kind == :leaves && arrival.cycle >= write.cycle }
    lines = (wake_done.cycle - strike.cycle).fdiv(Console.cycles_a_line).ceil
    moved = strike_moved(clock, write, lines)
    arrivals = moved.arrivals.map { |each| each.cycle == left.cycle && each.kind == :leaves ? each.with(cycle: left.cycle + ((lines + 1) * Console.cycles_a_line)) : each }
    difference = ->(recording) { GBA::WakeMoments.new(recording, player.sound_timeline, player.timed_audio, Console).own_sound_difference }

    assert_nil difference.(clock)
    assert_match(/after wake/, difference.(moved.with(arrivals: arrivals.sort_by(&:cycle))).to_s)
  end

  # Every write of the beep's voice on the chip, over a run that starts with +junk+ written where
  # the game keeps its count of waiting handlers (where it keeps one), falls inside the interrupt
  # that answered a blank.
  private def assert_beeps_struck_at_blanks(built, junk: nil)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "beeps.gba")
      built.write(path)
      core = RubyGBAEmulator::Core.new(path)
      begin
        at = built.built.var_addresses[:__sound_in_waiting_handler]
        core.bus_write32(at, junk) if junk && at
        clock = GBA::SoundClock.new(built.built.sound_clock_places).tap { |recording| recording.record(core, FRAMES) }
        blanks = clock.raises.select { |raised| raised.kind == :vblank }.map(&:cycle)
        beeps = clock.writes.select { |write| write.address == Hardware::REG_SOUND2CNT_H }
        outside = beeps.reject do |write|
          blank = blanks.reverse_each.find { |raised| raised <= write.cycle }
          left = blank && clock.arrivals.find { |arrival| arrival.kind == :leaves && arrival.cycle >= blank }
          left && write.cycle <= left.cycle
        end

        assert_operator beeps.size, :>=, 1, "the beep is heard"
        assert_empty outside.map(&:cycle), "beeps written outside a blank's interrupt"
      ensure
        core.destroy
      end
    end
  end

  # A handler that waits writes what it asks at the call. A plain handler's beep asked while it
  # works waits for its pass's end, and the waiting handler's noise does not take it along.
  def test_a_waiting_handlers_noise_does_not_strike_a_plain_handlers_beep
    built = game do |_music|
      count = 0
      define_sound :hit, frequency: 700, duty: :half
      work = 0
      waits = timer :waits, per_second: 7
      plain = timer :plain, per_second: 50
      waits.on_tick do
        repeat(6000) { work = work + 1 }
        noise :hit
        wait_vblank
      end
      plain.on_tick { beep :ping }
      game_loop do
        count = count + 1
        wait_vblank
      end
    end

    assert_beeps_struck_at_blanks(built)
  end

  def test_memory_that_holds_junk_at_power_on_writes_no_beep_at_the_call
    plain = loop_game { |count| beep :ping if count == 4 }
    waiting = game do |_music|
      count = 0
      waits = timer :waits, per_second: 7
      waits.on_tick { wait_vblank }
      game_loop do
        beep :ping if count == 4
        count = count + 1
        wait_vblank
      end
    end

    [plain, waiting].each { |built| assert_beeps_struck_at_blanks(built, junk: 0xA5A5A5A5) }
  end

  # A game whose wakes come twice a frame, so a wake falls on every blank, with a beep, and the
  # same recording with the wake of the beep's blank entered +cycles+ before that blank.
  private def beep_over_a_wake_entered_early(cycles, rate: Rational(16_777_216, 140_448))
    built = VBlank.build("GBAOWNEARLY", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: rate
      define_sound :ping, frequency: 1500, duty: :half, decay: :none, volume: 15
      music = songs :music, [SoundMomentsGame.long_two_part_tune]
      music.play 0
      count = 0
      game_loop do
        beep :ping if count == 5
        count = count + 1
        wait_vblank
      end
    end
    player = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: 16)
    clock = GBA::SoundClock.play(built, frames: 16)
    ping = ping_writes(frame: 0).last.value
    write = clock.writes.find { |each| each.address == Hardware::REG_SOUND2CNT_H && each.value == ping }
    blank = clock.raises.reverse_each.find { |raised| raised.kind == :vblank && raised.cycle <= write.cycle }.cycle
    entry = clock.arrivals.find { |arrival| arrival.kind == :wake && arrival.cycle >= blank }
    arrivals = clock.arrivals.map { |each| each.equal?(entry) ? each.with(cycle: blank - cycles) : each }
    recording = Recording.new(arrivals.sort_by.with_index { |each, at| [each.cycle, at] }, clock.raises, clock.writes,
                              clock.clock_raise_kind)
    GBA::WakeMoments.new(recording, player.sound_timeline, player.timed_audio, Console).own_sound_difference
  end

  # A timer can be raised up to one count, 1,024 cycles, before the moment asked for, by mGBA's
  # rule for its prescaler, which GBATEK does not settle: the wake it enters before the blank it
  # falls on is not held to have played ahead of that blank's beep. One raised more than a count
  # early is, and so is any wake on a blank clock, which the blank's own interrupt plays.
  def test_a_wake_entered_more_than_a_count_before_its_blank_is_over_the_blanks_beep
    assert_nil beep_over_a_wake_entered_early(1000)
    assert_match(/after wake/, beep_over_a_wake_entered_early(1100).to_s)
    assert_match(/after wake/, beep_over_a_wake_entered_early(1000, rate: Rational(16_777_216, 280_896)).to_s)
  end

  # An earlier sound left standing where the last asked should be.
  def test_an_earlier_sound_in_place_of_the_last_is_refused
    built = game do |_music|
      count = 0
      define_sound :pong, frequency: 700, duty: :half
      game_loop do
        if count == 4
          beep :ping
          beep :pong
        end
        count = count + 1
        wait_vblank
      end
    end
    player = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: FRAMES)
    clock = GBA::SoundClock.play(built, frames: FRAMES)
    ping = ping_writes(frame: 0).last.value
    writes = clock.writes.map { |write| write.address == Hardware::REG_SOUND2CNT_H ? write.with(value: ping) : write }
    altered = Recording.new(clock.arrivals, clock.raises, writes, clock.clock_raise_kind)
    moments = GBA::WakeMoments.new(altered, player.sound_timeline, player.timed_audio, Console)

    assert_match(/own sound/, moments.own_sound_difference.to_s)
  end

  def test_another_sound_on_the_right_voice_is_refused
    clock, = recorded
    writes = clock.writes.map do |write|
      write.address == Hardware::REG_SOUND2CNT_H ? write.with(value: write.value ^ 1) : write
    end

    assert_match(/own sound/, difference_of(writes: writes).to_s)
  end

  # Long enough for the first tick of a timer of seven a second, and no second.
  ONE_TICK = 14

  # A handler that waits writes its beep at the call, outside any interrupt: the one write a strike
  # outside a blank's interrupt is admitted for.
  private def waiting_recorded
    @waiting_recorded ||= begin
      built = game do |_music|
        count = 0
        tick = timer :tick, per_second: 7
        tick.on_tick do
          beep :ping
          wait_vblank
        end
        game_loop do
          count = count + 1
          wait_vblank
        end
      end
      player = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: ONE_TICK)
      [GBA::SoundClock.play(built, frames: ONE_TICK), player]
    end
  end

  private def waiting_difference_of(arrivals, writes: nil)
    clock, player = waiting_recorded
    altered = Recording.new(arrivals, clock.raises, writes || clock.writes, clock.clock_raise_kind)
    # The interpreter counts a timer's ticks at 60 frames a second and from before setting up,
    # so the first tick of this timer is a frame ahead of the console's: its beep is moved on that
    # frame, to the frame the cartridge's own tick falls in. Later ticks drift apart, so the run
    # holds one.
    frame = Rational(Console.cycles_a_frame)
    heard = player.timed_audio.map { |timed| timed.entry.first == :beep ? timed.with(moment: timed.moment + frame) : timed }
    GBA::WakeMoments.new(altered, player.sound_timeline, heard, Console).own_sound_difference
  end

  def test_a_waiting_handlers_beep_written_at_its_call_is_admitted
    clock, = waiting_recorded

    assert_nil waiting_difference_of(clock.arrivals)
  end

  # The same write from a handler that ran while the game worked must wait for its pass's end: one
  # run in its interrupt, and one not run by the game's wait.
  def test_the_same_write_from_a_handler_that_ran_while_the_game_worked_is_refused
    clock, = waiting_recorded
    struck = clock.arrivals.select { |arrival| arrival.kind == :own_sounds }
    assert_operator struck.size, :>=, 1, "the handler beeps"
    in_interrupt = clock.arrivals.flat_map do |arrival|
      next [arrival] unless arrival.kind == :own_sounds

      [arrival.with(kind: :enters), arrival]
    end
    not_waiting = clock.arrivals.reject { |arrival| %i[waiting_handlers waiting_handlers_returns].include?(arrival.kind) }

    assert_match(/outside a blank's interrupt/, waiting_difference_of(in_interrupt).to_s)
    assert_match(/outside a blank's interrupt/, waiting_difference_of(not_waiting).to_s)
  end

  # The waiting handler's recording with the arrivals of +kinds+ in its one call of a beep, and
  # the writes made in that call, +after+ cycles later: in place of them, or as well as them.
  private def waiting_strike_moved(after, kinds:, as_well: false)
    clock, = waiting_recorded
    from = clock.arrivals.find { |arrival| arrival.kind == :own_sounds }.cycle
    to = clock.arrivals.find { |arrival| arrival.kind == :own_sounds_returns && arrival.cycle >= from }.cycle
    call = clock.arrivals.reverse_each.find { |arrival| arrival.kind == :own_sound_now && arrival.cycle <= from }&.cycle || from
    back = clock.arrivals.find { |arrival| arrival.kind == :own_sound_now_returns && arrival.cycle >= to }&.cycle || to
    move = lambda do |events, moved|
      later = events.select(&moved).map { |event| event.with(cycle: event.cycle + after) }
      ((as_well ? events : events.reject(&moved)) + later).sort_by(&:cycle)
    end
    arrivals = move.call(clock.arrivals, ->(arrival) { kinds.include?(arrival.kind) && (call..back).cover?(arrival.cycle) })
    writes = move.call(clock.writes, ->(write) { (from..to).cover?(write.cycle) })
    waiting_difference_of(arrivals, writes: writes)
  end

  STRIKE_ARRIVALS = %i[own_sounds own_sounds_returns].freeze
  CALL_ARRIVALS = %i[own_sound_now own_sounds own_sounds_returns own_sound_now_returns].freeze

  def test_a_waiting_handlers_beep_struck_twice_for_one_call_is_refused
    said = waiting_strike_moved(40 * Console.cycles_a_line, kinds: STRIKE_ARRIVALS, as_well: true)

    assert_match(/outside a blank's interrupt/, said.to_s)
  end

  def test_a_waiting_handlers_beep_struck_half_a_frame_after_its_call_is_refused
    said = waiting_strike_moved(Console.cycles_a_frame / 2, kinds: STRIKE_ARRIVALS)

    assert_match(/outside a blank's interrupt/, said.to_s)
  end

  def test_a_waiting_handlers_call_made_twice_for_one_beep_heard_is_refused
    said = waiting_strike_moved(40 * Console.cycles_a_line, kinds: CALL_ARRIVALS, as_well: true)

    assert_match(/waiting handler/, said.to_s)
  end

  def test_a_beep_from_once_a_frame_is_struck_at_a_pass_end
    built = loop_game { |count| once_a_frame { beep :ping if count == 4 } }
    assert_struck_at_pass_ends(built)
  end

  # Turns of work that make a pass about three frames long, from how far a cartridge of a known
  # number of turns gets, so a faster lowering asks for more.
  private def three_frame_turns
    guess = 60_000
    passes = frames_each_pass_of(loop_game(turns: guess) { |_count| nil })
    (guess * 2.5 / (passes.sum.fdiv(passes.size) - 0.5)).round
  end

  # A game on no driver writes the chip where it beeps, as it always did: none of this is in it.
  def test_a_game_on_no_driver_carries_none_of_it
    built = VBlank.build("GBAOWNOLD", console: :gba, out: nil, err: nil) do
      enable_sound
      define_sound :ping, frequency: 1500
      game_loop do
        beep :ping
        wait_vblank
      end
    end

    refute built.built.sound_clock_places
  end
end
