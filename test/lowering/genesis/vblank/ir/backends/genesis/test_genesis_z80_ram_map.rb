# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# Where the song player's memory is in the Z80's 8 KB (Runtime::ClockPlayer). The program starts at
# nought and grows with each kind of note the player plays, the driver's pages and the player's
# variables sit at the top, and the per-voice records (falls, fades, shapes, and those of the kinds
# still to come) have a block of their own between them (ClockPlayer::VOICE_STATE). A record that
# lands on another's bytes, or a program that grows into the block, would corrupt a song with no
# error anywhere, so the map is held here.
class TestGenesisZ80RamMap < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Runtime = Genesis::Runtime
  Driver = Runtime::ClockDriver
  Player = Runtime::ClockPlayer

  Z80_RAM_BYTES = 0x2000

  # Each region the player and driver keep in the Z80's memory, as the first byte and the one past
  # its last.
  private def regions
    {
      ring: (Driver::RING...(Driver::RING + 0x100)),
      reader: (Driver::READER...(Driver::PROBE_REPLY + Driver::PROBE_REPLY_BYTES)),
      channels: (Player::CHANNEL_BASE...(Player::CHANNEL_BASE + (Player::SONG_CHANNELS * Player::CHANNEL_BYTES))),
      voice_state: (Player::VOICE_STATE...Player::VOICE_STATE_END),
      patch_buffer: (Player::PATCH_BUFFER...(Player::PATCH_BUFFER + Genesis::Z80SongTable::PATCH_BYTES)),
      stack: ((Player::PATCH_BUFFER + Genesis::Z80SongTable::PATCH_BYTES)...Player::STACK_TOP),
      sound_log: (Driver::SOUND_LOG...(Driver::SOUND_LOG + (2 * Driver::SOUND_LOG_ENTRIES))),
      mailbox: (Driver::MAILBOX...(Driver::MAILBOX + 0x20)),
      player: (Player::PLAYER...Player::PLAYER_END),
      top_state: (Player::TOP_STATE...(Player::OWN_MODE + 1)),
      effect_channels: (Player::EFFECT_CHANNEL_BASE...(Player::EFFECT_CHANNEL_BASE + (Player::EFFECT_CHANNELS * Player::CHANNEL_BYTES))),
      effects_state: (Player::EFFECT_STATE...(Player::EFFECT_STATE + (Player::EFFECT_CHANNELS * Player::EFFECT_STATE_BYTES))),
      effects_top: (Player::EFFECT_TEMPO_COUNT...(Player::EFFECTS_TOTAL + 1)),
      effects_player: (Player::EFFECT_TICK...(Player::ORDER_LIST + 4))
    }
  end

  def test_no_two_regions_share_a_byte
    list = regions.to_a
    list.combination(2) do |(name, one), (other_name, other)|
      refute one.begin < other.end && other.begin < one.end, "#{name} and #{other_name} share a byte of the Z80's memory"
    end
    list.each { |name, range| assert_operator range.end, :<=, Z80_RAM_BYTES, "#{name} is past the end of the Z80's memory" }
  end

  # No two of the player's variables are at one address: a byte two of them write is corrupted by
  # each in turn, with no error anywhere.
  def test_no_two_player_variables_share_an_address
    in_page = Player.constants.filter_map do |name|
      value = Player.const_get(name)
      [name, value] if name != :PLAYER && value.is_a?(Integer) && value >= Player::PLAYER && value < Player::PLAYER_END
    end
    in_page.group_by(&:last).each do |address, names|
      assert_equal 1, names.size, "#{names.map(&:first).join(' and ')} are both at #{format('%#06x', address)}"
    end
  end

  # The song's channel records follow the reader's reply, the stack and the instrument copy are
  # above them, and a request for the reply's room reaches no record.
  def test_the_channel_records_follow_the_readers_reply_and_stay_below_the_instrument_copy
    assert_equal Driver::PROBE_REPLY + Driver::PROBE_REPLY_BYTES, Player::CHANNEL_BASE
    assert_operator Player::CHANNEL_BASE + (Player::SONG_CHANNELS * Player::CHANNEL_BYTES), :<=, Player::PATCH_BUFFER
  end

  # The few bytes of top state and the effects' channel records fill the top of the memory, and
  # a channel's fields (the part head, then rank and flags) fit its record.
  def test_the_top_of_the_memory_holds_the_top_state_and_the_effects_channels
    assert_equal Player::PLAYER_END, Player::TOP_STATE
    assert_operator Player::EFFECT_CHANNEL_BASE + (Player::EFFECT_CHANNELS * Player::CHANNEL_BYTES), :<=, Z80_RAM_BYTES
    assert_operator Player::PART_PATCH_ENTRY + 2, :<=, Player::CHANNEL_RANK
    assert_operator Player::CHANNEL_FLAGS + 1, :<=, Player::CHANNEL_BYTES
  end

  # The owners of the four voices are in the player's page, which the power-on clears, and in one
  # 256-byte page (:owner_of_part adds a voice number to the low byte).
  def test_the_voices_owners_are_in_the_cleared_page_and_in_one_256_byte_page
    owners = Player::OWNERS...(Player::OWNERS + Player::RECORD_VOICES)

    assert_operator owners.end, :<=, Player::PLAYER_END
    assert_equal owners.begin >> 8, (owners.end - 1) >> 8
  end

  # The block was cut from 512 bytes to 320 so that the program, which the music volume and the
  # game's own sounds each add to, can have the 192 bytes: its swells' and own sound's bytes sit
  # at the top of the memory instead (TOP_STATE).
  def test_the_voice_records_have_room_for_the_kinds_still_to_come
    used = [Player::VOICE_RECORDS + (Player::RECORD_VOICES * Player::RECORD_BYTES), Player::HELD + 1, Player::SCALED + 16].max

    assert_operator Player::VOICE_STATE_END - used, :>=, 16, "room left in the block for the kinds still to come"
  end

  # Each kind's bytes in a voice's record sit inside the record and apart from the next kind's, for
  # every voice the kind has.
  def test_each_kind_keeps_to_its_own_bytes_of_a_voices_record
    kinds = [[:fall, Player::RECORD_FALL, Player::FALL_BYTES], [:fade, Player::RECORD_FADE, Player::FADE_BYTES],
             [:shapes, Player::RECORD_SHAPES, Player::SHAPE_BYTES], [:wobble, Player::RECORD_WOBBLE, Player::WOBBLE_BYTES],
             [:swell, Player::RECORD_SWELL, Player::SWELL_KEPT], [:slide, Player::RECORD_SLIDE, Player::SLIDE_BYTES],
             [:shape_count, Player::SHAPE_COUNT_LOW - Player::VOICE_RECORDS, 1]]

    kinds.combination(2) do |(name, from, bytes), (other, other_from, other_bytes)|
      refute from < other_from + other_bytes && other_from < from + bytes, "#{name} and #{other} share a byte of a voice's record"
    end
    kinds.each { |name, from, bytes| assert_operator from + bytes, :<=, Player::RECORD_BYTES, "#{name} runs past the record" }
    assert_equal Player::VOICE_RECORDS + (Player::RECORD_VOICES * Player::RECORD_BYTES), Player::SCALARS
  end

  # The largest program the player makes: songs, the music volume that stops the count while silent,
  # and the game's own sounds. What a sound effect with a name will add (its code and its records)
  # is built into the room this leaves, so a change that takes it back fails here. An FM
  # instrument's load as a run of an operator's writes freed about 600 bytes (the program was 6,466
  # bytes of the 6,848): the room is held at 950.
  LARGEST_PROGRAM_MOST_BYTES = Player::VOICE_STATE - 950

  private def largest_program
    game = VBlank.game("Z80 LARGEST", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: 50
      tune = VBlank::Audio::Score.new(tempo: 60, ticks_per_beat: 24, length: 4, plays_once: true,
                                      parts: [VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :C4, length: 1)])])
      tunes = songs :music, [tune]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        music_volume 50 if count == 3
        beep 880, decay: :fast if count == 4
        noise :explosion if count == 5
        stop_wave if count == 6
        count += 1
        wait_vblank
      end
    end
    plan = Runtime::Wakes.plan_of(game.program(console: :genesis))
    Driver.with_clock_driver_built(plays_songs: true) do
      Driver.with_own_sounds(true) { Driver.with_music_volume(true, silent_stops: true) { Driver.program(plan) } }
    end
  end

  def test_the_largest_program_leaves_room_for_the_sound_effects_that_have_names
    program = largest_program

    assert_operator program.code.size, :<=, LARGEST_PROGRAM_MOST_BYTES, "the largest program is #{program.code.size} bytes, #{program.code.size - LARGEST_PROGRAM_MOST_BYTES} over"
  end

  # The sound effects' bytes are all in the memory the power-on clears (a game with effects clears
  # the top of it as far as the end), and each effect's state is the size of the state's fields.
  def test_the_sound_effects_bytes_are_in_the_memory_the_power_on_clears
    [Player::EFFECT_TICK, Player::ORDER_LIST + 3, Player::EFFECT_CHANNEL_BASE, Player::EFFECT_STATE, Player::EFFECTS_BASE + 1].each do |place|
      assert_operator place, :>=, Player::PLAYER
      assert_operator place, :<, Z80_RAM_BYTES
    end
    assert_equal Player::EFFECT_CHANNEL_BASE, Player::ORDER_LIST + 4
    assert_operator Player::STATE_LEFT + 2, :<=, Player::EFFECT_STATE_BYTES
  end

  # A game with sound effects (and its own sounds, the most it can have: the music volume is refused
  # with them) is built with room to spare below the voice records.
  def test_a_game_with_sound_effects_leaves_room_below_the_voice_records
    tune = VBlank::Audio::Score.new(tempo: 60, ticks_per_beat: 24, length: 4, plays_once: true,
                                    parts: [VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :C4, length: 1)])])
    game = VBlank.game("Z80 EFFECTS ROOM", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: 50
      tunes = songs :music, [tune]
      sound_effects :sfx, { chime: tune }
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        beep 880, decay: :fast if count == 4
        noise :explosion if count == 5
        stop_wave if count == 6
        count += 1
        wait_vblank
      end
    end
    plan = Runtime::Wakes.plan_of(game.program(console: :genesis))
    program = Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) { Driver.with_own_sounds(true) { Driver.program(plan) } }

    assert_operator program.code.size + 100, :<=, Player::VOICE_STATE, "the program is #{program.code.size} bytes"
  end

  # A game with sound effects keeps two things in the block where the music volume keeps its tables
  # (a game with both is refused): the effects' traits and a record nobody reads. They sit past
  # the byte every game keeps there (HELD), inside the block, and apart from each other, so a byte
  # put over either fails here.
  def test_the_effects_traits_and_the_unread_record_sit_in_the_voice_block_apart_from_each_other
    traits = Player::EFFECT_TRAITS...(Player::EFFECT_TRAITS + (2 * Player::EFFECT_CHANNELS))
    unread = Player::UNREAD_RECORD...(Player::UNREAD_RECORD + Player::RECORD_BYTES)
    block = Player::VOICE_STATE...Player::VOICE_STATE_END

    [traits, unread].each { |range| assert block.cover?(range.begin) && block.cover?(range.end - 1) }
    refute traits.begin < unread.end && unread.begin < traits.end, "the traits and the unread record share a byte"
    [traits, unread].each { |range| refute range.cover?(Player::HELD), "HELD is under a byte of the effects" }
    refute (Player::VOICE_RECORDS...Player::SCALARS).cover?(traits.begin), "the traits are in a voice's record"
  end

  # The two bytes a game with `effects_at_once:` counts room in sit in the block where the music
  # volume keeps its level (refused with effects), the room the byte after the count (the routines
  # reach it by one step of L), apart from the traits, the unread record and HELD.
  def test_the_effects_at_once_counts_sit_in_the_voice_block_apart_from_the_other_effects_bytes
    counts = Player::EFFECTS_FREE..Player::EFFECTS_ROOM
    block = Player::VOICE_STATE...Player::VOICE_STATE_END

    assert_equal Player::EFFECTS_FREE + 1, Player::EFFECTS_ROOM
    assert_equal Player::EFFECTS_FREE >> 8, Player::EFFECTS_ROOM >> 8
    assert block.cover?(counts.begin) && block.cover?(counts.end)
    refute counts.cover?(Player::HELD)
    refute counts.cover?(Player::EFFECT_TRAITS), "the counts are over the traits"
    refute counts.cover?(Player::UNREAD_RECORD), "the counts are over the unread record"
  end

  # The count of effects and the room are the bytes the music volume keeps its level in (LEVEL,
  # LEVEL_WANTED). A game with both would have each overwrite the other, so ClockEffects.emit
  # refuses a player built with the music volume. This test says the overlap: when a game may have
  # effects and the music volume together, the bytes must move first, and this fails until they do.
  def test_the_effects_at_once_counts_are_the_music_volumes_level_bytes_and_a_player_with_both_is_refused
    assert_equal Player::LEVEL, Player::EFFECTS_FREE
    assert_equal Player::LEVEL_WANTED, Player::EFFECTS_ROOM
    tune = VBlank::Audio::Score.new(tempo: 60, ticks_per_beat: 24, length: 4, plays_once: true,
                                    parts: [VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :C4, length: 1)])])
    game = VBlank.game("Z80 BOTH", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: 50
      tunes = songs :music, [tune]
      sound_effects :sfx, { chime: tune }
      game_loop do
        tunes.play 0
        wait_vblank
      end
    end
    plan = Runtime::Wakes.plan_of(game.program(console: :genesis))

    assert_raises(Genesis::Z80::Error) do
      Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) { Driver.with_music_volume(true) { Driver.program(plan) } }
    end
  end

  # A sound program that would run into the voice records is refused when it is built, in plain
  # words, never built to play wrong (no game has one that big: the largest build has room left,
  # below).
  def test_a_sound_program_past_the_voice_records_is_refused_in_plain_words
    Driver.refuse_oversized_program!(Player::VOICE_STATE)
    error = assert_raises(Genesis::LoweringError) { Driver.refuse_oversized_program!(Player::VOICE_STATE + 1) }

    assert_includes error.message, "sound processor"
    assert_includes error.message, "1 more"
  end

  # The largest build a game can ask for with the effects limit and a wave beside its songs, effects
  # and own sounds still builds, with the room a recorded part takes beside it.
  def test_a_game_with_effects_a_limit_and_a_wave_still_fits_below_the_voice_records
    tune = VBlank::Audio::Score.new(tempo: 60, ticks_per_beat: 24, length: 4, plays_once: true,
                                    parts: [VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :C4, length: 1)])])
    game = VBlank.game("Z80 LARGEST", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: 50, effects_at_once: 2
      tunes = songs :music, [tune]
      sound_effects :sfx, { chime: tune }
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        beep 880, decay: :fast if count == 4
        noise :explosion if count == 5
        stop_wave if count == 6
        wave :square, :C4 if count == 7
        count += 1
        wait_vblank
      end
    end
    plan = Runtime::Wakes.plan_of(game.program(console: :genesis))
    program = Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) { Driver.with_own_sounds(:wave) { Driver.program(plan) } }

    assert_operator program.code.size, :<=, Player::VOICE_STATE - 600, "the program is #{program.code.size} bytes"
  end

  def test_the_program_ends_below_the_voice_records_with_room_to_grow
    program = Driver.with_clock_driver_built(plays_songs: true) do
      Driver.program(Runtime::Wakes.plan_of(SoundMomentsGame.program(console: :genesis, song_on: { 2 => nil }, chime_on: { 5 => nil })))
    end

    assert_operator program.code.size + 0x400, :<=, Player::VOICE_STATE, "the program is #{program.code.size} bytes"
  end
end
