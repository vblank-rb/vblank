# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "stringio"

# Which rank holds each PSG voice with the Z80 playing the songs (ClockPlayer :claim_channel,
# Reference::Player#claim_channel): a part's note on a voice a higher rank holds is neither written
# nor logged, while the part keeps its time; a part holds its voice while a note sounds and lets it
# go at a rest; a song that stops frees its voices. No game can make a sound effect on the Z80 yet,
# so the tests put a holder in the player's memory (OWNERS) as the effect that holds a voice will.
#
# The same file holds the game's own silence (OWN_SILENCE) over the PSG voices, which no verb sends
# yet, put in the request ring by hand.
class TestGenesisZ80ChannelOwnership < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Runtime = Genesis::Runtime
  Driver = Runtime::ClockDriver
  Player = Runtime::ClockPlayer
  Chip = Genesis::ChipWrites
  Score = VBlank::Audio::Score

  WAKES = 50
  # A rank no song has: the song's rank is its place among the game's ranks, which is 1 here.
  HIGHER_RANK = 20
  # The song's rank is the second of the game's, after the effect's.
  SONG_PLACE = 2

  # A game whose channels can hold voices is a game with sound effects (the player numbers the
  # requests that come after the effects' by that), so each game here has one it never plays.
  private def unplayed_effect = Score.new(tempo: 60, ticks_per_beat: 24, length: 2, plays_once: true, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C5, length: 1)])])

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  # A note on every tick, so a voice that is written changes its length of wave at once.
  private def ruler(keys, length) = (0...length).map { |tick| note(tick, keys[tick % keys.size], 1, volume: 5) }

  # Two parts on the two square voices, the first the voice 0's and the second the voice 1's.
  private def score(length: 200, plays_once: false, priority: 3, rest_at: nil)
    first = rest_at ? ruler(%i[C5 D5], length).reject { |each| each.at >= rest_at } : ruler(%i[C5 D5], length)
    Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: plays_once, priority: priority,
              parts: [Score::Part.new(notes: first), Score::Part.new(notes: ruler(%i[E5 F5], length))])
  end

  # A game that plays the song from pass 2 and has a beep it never makes, so the Z80 takes the
  # game's own sounds (their requests are what the second half of the file puts in the ring).
  private def game_of(song, effects: true)
    chime = unplayed_effect
    proc do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, [song]
      sound_effects :sfx, { chime: chime } if effects
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        beep 880 if count == 100_000
        noise :explosion if count == 100_000
        count += 1
        wait_vblank
      end
    end
  end

  # The cartridge run in the emulator, handed to the block with the core.
  private def with_core(game)
    rom = Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) do
      VBlank.build("Z80 OWNER", console: :genesis, out: StringIO.new, err: StringIO.new, &game)
    end
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.bin")
      rom.write(path)
      core = VBlank::Console.for(:genesis).open_core(path, save_dir: dir)
      begin
        yield core
      ensure
        core.destroy
      end
    end
  end

  # A voice's owner: the place of the rank in the low bits (and the bit an effect's rank has),
  # without the bit that says it has been held.
  private def owner(core, voice) = core.z80_ram_read8(Player::OWNERS + voice) & ~(1 << Player::OWNER_SEEN_BIT)

  private def hold(core, voice, rank) = core.z80_ram_write8(Player::OWNERS + voice, rank)

  # A voice's length of wave and loudness, as the PSG has them.
  private def voice_registers(core, voice) = core.psg_registers.values_at(2 * voice, (2 * voice) + 1)

  private def run_frames(core, count) = Array.new(count) { core.run_frame }

  # Each frame's registers of +voice+ over +frames+ frames.
  private def written_over(core, voice, frames)
    Array.new(frames) do
      core.run_frame
      voice_registers(core, voice)
    end
  end

  # The z80 program of +game+ built with or without voices that can be held.
  private def player_of(game, holds_voices:)
    program = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis)).tap do |builder|
      builder.instance_eval(&game)
      builder.finalize_program
    end.program
    Driver.with_clock_driver_built(plays_songs: true, holds_voices: holds_voices) { Driver.program(Runtime::Wakes.plan_of(program)) }
  end

  # A game with songs alone has one rank in play at a time, so nothing can hold a voice above a
  # part: its player has no claim, no owners' bookkeeping and no shared tone routine, and is the
  # bytes it was. A game whose channels can hold voices has them.
  def test_a_game_that_cannot_hold_a_voice_is_built_without_the_claim
    without = player_of(game_of(score, effects: false), holds_voices: false)
    with = player_of(game_of(score), holds_voices: true)

    %i[claim_channel owner_of_part owner_released tone_written finishing_yielded].each do |label|
      assert_raises(KeyError, "#{label} is in a game that cannot hold a voice") { without.address_of(label) }
      assert_operator with.address_of(label), :>, 0, label.to_s
    end
  end

  # The claim is for a game that can hold a voice and nothing else: with nothing held, the player
  # without it makes the log the player with it makes, and both make the interpreter's.
  def test_the_player_without_the_claim_logs_what_the_one_with_it_logs_when_nothing_is_held
    programs = [false, true].map do |effects|
      VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis)).tap do |builder|
        builder.instance_eval(&game_of(score, effects: effects))
        builder.finalize_program
      end.program
    end
    logs = [false, true].zip(programs).map do |holds, program|
      Driver.with_clock_driver_built(plays_songs: true, holds_voices: holds) { Genesis::HeadlessRun.new.run(program, frames: 90) }.z80_log.entries
    end
    program = programs.first
    interpreter = Reference.new.run(program, frames: 90).audio
    common = logs.map(&:size).min

    assert_operator common, :>=, 30
    assert_equal logs.first.first(common), logs.last.first(common)
    both = [common, interpreter.size].min

    assert_operator both, :>=, 30
    assert_equal interpreter.first(both), logs.first.first(both)
  end

  def test_a_part_holds_its_voice_at_the_songs_rank_while_it_sounds
    with_core(game_of(score)) do |core|
      run_frames(core, 30)

      assert_equal [SONG_PLACE, SONG_PLACE], [owner(core, 0), owner(core, 1)]
      assert_equal [0, 0], [owner(core, 2), owner(core, 3)]
    end
  end

  def test_a_song_with_no_priority_holds_nothing_and_a_song_that_stops_frees_its_voices
    with_core(game_of(score(priority: 0, length: 20, plays_once: true))) do |core|
      run_frames(core, 20)

      assert_equal [0, 0], [owner(core, 0), owner(core, 1)]
    end
    with_core(game_of(score(length: 20, plays_once: true))) do |core|
      run_frames(core, 20)

      assert_equal [SONG_PLACE, SONG_PLACE], [owner(core, 0), owner(core, 1)]
      run_frames(core, 90)

      assert_equal [0, 0, 0, 0], (0..3).map { |voice| owner(core, voice) }
    end
  end

  def test_a_rest_lets_the_voice_go
    with_core(game_of(score(rest_at: 10))) do |core|
      run_frames(core, 20)

      assert_equal SONG_PLACE, owner(core, 0)
      run_frames(core, 60)

      assert_equal 0, owner(core, 0), "the first part has no note after tick 10"
      assert_equal SONG_PLACE, owner(core, 1)
    end
  end

  # The part whose voice a higher rank holds is silent there, and the other part plays on.
  def test_a_part_whose_voice_is_held_by_a_higher_rank_writes_nothing
    with_core(game_of(score)) do |core|
      run_frames(core, 30)
      hold(core, 0, HIGHER_RANK)
      held = written_over(core, 0, 20)
      other = written_over(core, 1, 20)

      assert_equal 1, held.uniq.size, "the held voice is written no more"
      assert_operator other.uniq.size, :>, 1, "the part on the other voice plays on"
      assert_equal HIGHER_RANK, owner(core, 0), "the part does not take the voice"
    end
  end

  # The yielding part keeps its time: when the holder goes, its next note is the one the song has
  # reached, not where it left off.
  def test_a_part_that_yielded_plays_again_when_the_voice_is_free_and_keeps_time
    with_core(game_of(score)) do |core|
      run_frames(core, 30)
      hold(core, 0, HIGHER_RANK)
      run_frames(core, 20)
      hold(core, 0, 0)
      again = written_over(core, 0, 20)

      assert_operator again.uniq.size, :>, 1
      assert_equal SONG_PLACE, owner(core, 0)
    end
  end

  # A part of a rank equal to the holder's is not below it: it plays.
  def test_a_part_of_the_holders_own_rank_plays
    with_core(game_of(score)) do |core|
      run_frames(core, 30)
      hold(core, 0, SONG_PLACE)

      assert_operator written_over(core, 0, 20).uniq.size, :>, 1
    end
  end

  # A yielded note logs nothing: the log's count stays where only the other part adds to it.
  def test_a_part_that_yielded_logs_nothing
    with_core(game_of(score)) do |core|
      run_frames(core, 30)
      before = logged(core)
      run_frames(core, 20)
      both = logged(core) - before
      hold(core, 0, HIGHER_RANK)
      before = logged(core)
      run_frames(core, 20)
      one = logged(core) - before

      assert_operator both, :>, 20
      # Each part logs the same number of entries a tick, so one part of two is about half.
      assert_operator one * 3, :<=, both * 2, "the held voice's notes are not in the log"
    end
  end

  # The first number of the game's own sounds' requests in a player that holds voices.
  private def own_request_base = Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) { Player.own_request_base }

  private def logged(core) = core.z80_ram_read8(Driver::SOUND_LOGGED) | (core.z80_ram_read8(Driver::SOUND_LOGGED + 1) << 8)

  # --- The game's own silence over the PSG voices, put in the ring by hand ---

  # A command in the request ring as the 68000 codes it, taken at the Z80's next wake: the batch's
  # tag, the count of commands, then the request and its two numbers (a long each, high byte first).
  private def send_request(core, request, first, second)
    tail = core.z80_ram_read8(Driver::TAIL)
    bytes = [core.z80_ram_read8(Driver::DUE_BLANK), 1, request, *long_bytes(first), *long_bytes(second)]
    bytes.each_with_index { |byte, at| core.z80_ram_write8(Driver::RING + ((tail + at) & 0xFF), byte) }
    core.z80_ram_write8(Driver::HEAD, (tail + bytes.size) & 0xFF)
    4.times { core.run_frame }
  end

  private def long_bytes(value) = [24, 16, 8, 0].map { |shift| (value >> shift) & 0xFF }

  private def silent_game
    chime = unplayed_effect
    proc do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      sound_effects :sfx, { chime: chime }
      tunes = songs :music, [Score.new(tempo: 60, ticks_per_beat: 24, length: 4, plays_once: true, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4, length: 1)])])]
      count = 0
      game_loop do
        tunes.play 0 if count == 100_000
        beep 880 if count == 100_000
        noise :explosion if count == 100_000
        count += 1
        wait_vblank
      end
    end
  end

  # Own silence stops each PSG voice whose bit is set to the loudness register's silent value
  # (0x9F, 0xBF, 0xFF for voices 0, 1 and 3) and leaves the wave voice's bit, which is no PSG
  # voice, alone.
  def test_own_silence_writes_silence_to_the_psg_voices_whose_bits_are_set_and_skips_the_wave_bit
    request_base = own_request_base
    with_core(silent_game) do |core|
      run_frames(core, 4)
      send_request(core, request_base + Player::OWN_BEEP, 0, 0)
      send_request(core, request_base + Player::OWN_NOISE, 1, 0) # row 0 is the beep, row 1 the noise

      assert_empty core.psg_registers.values_at(3, 7).select { |level| level == 15 }, "the beep's voice and the noise voice are loud before"
      send_request(core, request_base + Player::OWN_SILENCE, 0b1111, 0)

      assert_equal [15, 15], core.psg_registers.values_at(3, 7), "voices 1 and 3 are silent, the wave voice's bit is skipped"
    end
  end

  def test_own_silence_leaves_a_voice_whose_bit_is_not_set_alone
    request_base = own_request_base
    with_core(silent_game) do |core|
      run_frames(core, 4)
      send_request(core, request_base + Player::OWN_BEEP, 0, 0)
      send_request(core, request_base + Player::OWN_NOISE, 1, 0) # row 0 is the beep, row 1 the noise
      send_request(core, request_base + Player::OWN_SILENCE, 0b0010, 0)

      assert_equal 15, core.psg_registers.fetch(3)
      refute_equal 15, core.psg_registers.fetch(7)
    end
  end
end
