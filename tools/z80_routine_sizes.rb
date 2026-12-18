# frozen_string_literal: true

# Where the Genesis sound processor's program bytes go, label by label, for the largest build the
# player makes: songs, the music volume and the game's own sounds.
#
#   ruby -Ilib tools/z80_routine_sizes.rb
#
# A routine's size is the bytes from its label to the next label, so a label placed inside a
# routine (a loop's top) splits it; the table is for finding what is big, not an exact ledger.
# It ends with the program's total and how far that is from the limit the voice records start at.

require "vblank"

genesis = VBlank::IR::Backends::Genesis
driver = genesis::Runtime::ClockDriver
player = genesis::Runtime::ClockPlayer

score = VBlank::Audio::Score
notes = (0...40).map { |tick| score::Note.new(at: tick, key: tick.even? ? :C5 : :D5, length: 1, volume: 5) }
song = score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true, parts: [score::Part.new(notes: notes)])

game = VBlank.game("Z80 SIZES", consoles: %i[genesis]) do
  enable_sound
  sound_driver interrupts_per_second: 50
  tunes = songs :music, [song]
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

plan = genesis::Runtime::Wakes.plan_of(game.program(console: :genesis))
z80 = driver.with_clock_driver_built(plays_songs: true) do
  driver.with_own_sounds(true) { driver.with_music_volume(true, silent_stops: true) { driver.program(plan) } }
end

labels = z80.label_addresses.sort_by { |_name, at| at }
labels.each_with_index do |(name, at), index|
  following = labels[index + 1]&.last || z80.code.size
  puts format("%6d  %5d  %s", at, following - at, name)
end
puts format("program %d bytes, limit %d, room %d", z80.code.size, player::VOICE_STATE, player::VOICE_STATE - z80.code.size)
