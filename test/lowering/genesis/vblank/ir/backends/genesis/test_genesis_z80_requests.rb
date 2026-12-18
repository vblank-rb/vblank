# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "tmpdir"
require "stringio"

# A Genesis game on its sound driver's timer, built with the Z80 clock driver, hands the Z80 each
# pass's sound requests as a batch coded into a ring in the Z80's memory, at the pass's wait; the
# Z80 takes the batch at its first wake after. The 68000's player still does the work. (Test build
# only.)
class TestGenesisZ80Requests < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Runtime = Genesis::Runtime
  Driver = Runtime::ClockDriver

  FRAMES = 40
  # Passes of the game that ask: pass c ends at blank c + 2 (SoundMomentsGame).
  SONG_PASS = 2
  CHIME_PASS = 5

  private def game
    tune = SoundMomentsGame.tune
    chime = SoundMomentsGame.chime
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      effects = sound_effects :sfx, { chime: chime }
      tunes = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        tunes.play 0 if count == SONG_PASS
        effects.play :chime if count == CHIME_PASS
        count = count + 1
        wait_vblank
      end
    end
  end

  Played = Data.define(:ring, :names, :mailbox, :published_at, :taken_at, :wake_spans, :arrivals)

  private def played(game = self.game, frames: FRAMES)
    rom = Driver.with_clock_driver_built do
      VBlank.build("Z80REQ", console: :genesis, out: StringIO.new, err: StringIO.new, &game)
    end
    program = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis)).tap do |builder|
      builder.instance_eval(&game)
      builder.finalize_program
    end.program
    driver = Driver.program(Runtime::Wakes.plan_of(program))
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.bin")
      rom.write(path)
      core = VBlank::Console.for(:genesis).open_core(path, save_dir: dir)
      begin
        clock = Genesis::SoundClock.new(rom.built.code)
        core.watch_arrivals(clock.addresses + [rom.built.code.fetch("rt_clock_driver_published")])
        wake_at = driver.address_of(:wake_entry)
        returns_at = driver.address_of(:wake_return)
        taken_at = driver.address_of(:batch_taken)
        kinds = { wake_at => :wake, returns_at => :wake_returns, taken_at => :batch_taken }
        core.watch_z80_arrivals([wake_at, returns_at, taken_at])
        frames.times { core.run_frame }
        dropped, z80 = core.take_z80_arrivals
        assert_equal 0, dropped
        published = core.take_arrivals.last.select { |address, _| address == rom.built.code.fetch("rt_clock_driver_published") }.map(&:last)
        ring = (0...Driver::RING + 256 - Driver::RING).map { |at| core.z80_ram_read8(Driver::RING + at) }
        mailbox = %i[BLANKS HEAD TAIL TAKEN PUBLISHED LOST].to_h { |name| [name, core.z80_ram_read8(Driver.const_get(name))] }
        Played.new(ring: ring, names: request_names(rom), mailbox: mailbox, published_at: published,
                   taken_at: z80.select { |address, _| address == taken_at }.map(&:last), wake_spans: wake_spans(z80, wake_at, returns_at),
                   arrivals: z80.map { |address, clock| Genesis::Z80WakeOrder::Arrival.new(kinds.fetch(address), clock) })
      ensure
        core.destroy
      end
    end
  end

  # The name of each request number: the cartridge's table of the routines a request can name.
  private def request_names(rom)
    code = rom.built.code
    at = code.fetch("rt_clock_driver_requests")
    by_address = code.to_h { |label, address| [address, label] }
    bytes = rom.buffer.byteslice(at, 4 * 12).unpack("N*")
    bytes.take_while { |address| by_address.key?(address) }.map { |address| by_address.fetch(address) }
  end

  private def wake_spans(z80, wake_at, returns_at)
    z80.each_index.filter_map do |index|
      address, clock = z80[index]
      next unless address == wake_at

      ended = z80[(index + 1)..].find { |later, _| later == returns_at }
      [clock, ended&.last]
    end
  end

  # The batches in the ring from its start, as [tag, [[request, first number, second number]]].
  private def batches_of(run, count)
    at = 0
    Array.new(count) do
      tag, commands = run.ring[at], run.ring[at + 1]
      at += 2
      list = Array.new(commands) do
        id = run.ring[at]
        numbers = [run.ring[at + 1, 4], run.ring[at + 5, 4]].map { |four| four.inject(0) { |all, byte| (all << 8) | byte } }
        at += Driver::COMMAND_BYTES
        [run.names.fetch(id), *numbers]
      end
      [tag, list]
    end
  end

  # A pass that asks more than the queue holds applies it part way through (heard early, as the game
  # plays on), and a game that stops applies what its last pass asked as it stops: both go to the
  # ring too, tagged with the blank that ends the pass.
  private def asking_game(asks:, stop: false)
    chime = SoundMomentsGame.chime
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      effects = sound_effects :sfx, { chime: chime }
      count = var(:count, 0)
      game_loop do
        if count == 2
          asks.times { effects.play :chime }
          halt if stop
        end
        count = count + 1
        wait_vblank
      end
    end
  end

  def test_a_game_that_stops_publishes_the_requests_of_its_last_pass
    run = played(asking_game(asks: 3, stop: true), frames: 12)
    tags_and_commands = batches_of(run, run.mailbox.fetch(:PUBLISHED)).map { |tag, commands| [tag, commands.map(&:first)] }

    assert_equal 0, run.mailbox.fetch(:LOST)
    assert_includes tags_and_commands.map(&:last), ["rt_sfx_play_applied"] * 3
  end

  # More requests than the ring takes at once cannot be published whole; they are counted, not
  # dropped without a word, and the request the queue held after them is published at the pass's
  # end.
  def test_a_pass_that_fills_the_queue_publishes_part_way_through_and_at_its_end
    run = played(asking_game(asks: Runtime::Wakes::MOST_REQUESTS + 1), frames: 12)

    assert_equal 1, run.mailbox.fetch(:LOST), "the full queue is too much for the ring, and is counted"
    assert_equal [1, 1], [run.mailbox.fetch(:PUBLISHED) - 1, batches_of(run, run.mailbox.fetch(:PUBLISHED)).last.last.size]
  end

  # Three batches: the setup pass's own sound log entry (at blank 1, where the first pass ends), the
  # song asked for in pass 2 and the chime in pass 5.
  def test_each_passs_requests_are_a_batch_in_the_ring_tagged_with_the_blank_that_ends_the_pass
    run = played

    assert_equal [3, 3, 0], run.mailbox.values_at(:PUBLISHED, :TAKEN, :LOST)
    setup, song, chime = batches_of(run, 3).map { |tag, commands| [tag, commands.map(&:first)] }
    assert_equal [1, ["rt_sound_log"]], setup
    assert_equal [SONG_PASS + 2, ["rt_music_play_from_list_applied"]], song
    assert_equal [CHIME_PASS + 2, ["rt_sfx_play_applied"]], chime
  end

  # Which wake takes which batch is the checker's rule (Z80WakeOrder, held in the checked run of
  # test_genesis_z80_checked_run.rb against the interpreter's moments); here, that every batch is
  # taken, each inside a wake and after the 68000 put it in the ring.
  def test_the_z80_takes_each_batch_inside_a_wake_after_it_is_put_in
    run = played

    assert_equal 3, run.taken_at.size
    run.taken_at.zip(run.published_at).each do |taken, put_in|
      assert_operator taken, :>, put_in
      assert(run.wake_spans.any? { |entered, returned| taken.between?(entered, returned) }, "a batch taken at clock #{taken} is inside a wake")
    end
  end
end
