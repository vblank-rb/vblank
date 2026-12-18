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
      reader: (Driver::READER...(Driver::PROBE_REPLY + 0xFF)),
      voice_state: (Player::VOICE_STATE...Player::VOICE_STATE_END),
      patch_buffer: (Player::PATCH_BUFFER...(Player::PATCH_BUFFER + Genesis::Z80SongTable::PATCH_BYTES)),
      stack: ((Player::PATCH_BUFFER + Genesis::Z80SongTable::PATCH_BYTES)...Player::STACK_TOP),
      sound_log: (Driver::SOUND_LOG...(Driver::SOUND_LOG + (2 * Driver::SOUND_LOG_ENTRIES))),
      mailbox: (Driver::MAILBOX...(Driver::MAILBOX + 0x20)),
      player: (Player::PLAYER...Player::PARTS),
      parts: (Player::PARTS...(Player::PARTS + (Genesis::Z80SongTable::MOST_PARTS * Player::PART_BYTES))),
      top_state: (Player::TOP_STATE...(Player::OWN_MODE + 1))
    }
  end

  def test_no_two_regions_share_a_byte
    list = regions.to_a
    list.combination(2) do |(name, one), (other_name, other)|
      refute one.begin < other.end && other.begin < one.end, "#{name} and #{other_name} share a byte of the Z80's memory"
    end
    list.each { |name, range| assert_operator range.end, :<=, Z80_RAM_BYTES, "#{name} is past the end of the Z80's memory" }
  end

  # The few bytes that follow the parts' records sit where the last part's ends.
  def test_the_top_state_follows_the_parts
    assert_equal Player::PARTS + (Genesis::Z80SongTable::MOST_PARTS * Player::PART_BYTES), Player::TOP_STATE
  end

  # The block was cut from 512 bytes to 320 so that the program, which the music volume and the
  # game's own sounds each add to, can have the 192 bytes: its swells' and own sound's bytes sit
  # at the top of the memory instead (TOP_STATE).
  def test_the_voice_records_have_room_for_the_kinds_still_to_come
    used = [Player::FALLS + (4 * Player::FALL_BYTES), Player::FADES + (4 * Player::FADE_BYTES),
            Player::SHAPES + (Player::SHAPE_VOICES * Player::SHAPE_BYTES), Player::SLIDE + Player::SLIDE_BYTES,
            Player::WOBBLES + (Player::WOBBLE_VOICES * Player::WOBBLE_BYTES), Player::HELD + 1,
            Player::SCALED + 16, Player::SWELLS + (Player::SWELL_VOICES * Player::SWELL_BYTES)].max

    assert_operator Player::VOICE_STATE_END - used, :>=, 64, "room left in the block for the kinds still to come"
  end

  def test_the_program_ends_below_the_voice_records_with_room_to_grow
    program = Driver.with_clock_driver_built(plays_songs: true) do
      Driver.program(Runtime::Wakes.plan_of(SoundMomentsGame.program(console: :genesis, song_on: { 2 => nil }, chime_on: { 5 => nil })))
    end

    assert_operator program.code.size + 0x400, :<=, Player::VOICE_STATE, "the program is #{program.code.size} bytes"
  end
end
