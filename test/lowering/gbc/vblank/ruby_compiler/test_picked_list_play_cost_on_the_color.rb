# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "stringio"

# A sound of a list given a name the game picks, on the Game Boy Color, where each `play` line of
# a list costs some bytes for every effect in it: the pick is one `play` line and each name costs
# the same few bytes however long the list is.
class TestPickedListPlayCostOnTheColor < Minitest::Test
  include RubyAnswers

  NAMES = 40

  # What each name of the list can add to the cartridge over a `play` of a number the game works
  # out: a test of the name and the number of its entry. A `play` line for each name adds far
  # more, as much for each as the list is long.
  MOST_BYTES_A_NAME = 48

  def test_each_name_of_a_picked_play_adds_a_few_bytes
    numbered = bytes_of(proc { |sfx, n, _names| sfx.play(n % NAMES) })
    picked = bytes_of(proc { |sfx, n, names| sfx.play(names[n % NAMES]) })

    assert_operator (picked - numbered) / NAMES, :<, MOST_BYTES_A_NAME,
                    "#{NAMES} names picked cost #{picked - numbered} bytes over a number"
  end

  private def bytes_of(line)
    names = Array.new(NAMES) { |i| :"e#{i}" }
    part = VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :C5)])
    effects = names.to_h { |name| [name, VBlank::Audio::Score.new(tempo: 150, parts: [part], length: 2)] }
    game = proc do
      screen :bitmap
      enable_sound
      sfx = sound_effects :sfx, effects
      n = 0
      game_loop do
        n += 1
        instance_exec(sfx, n, names, &line)
      end
    end
    block = game_block_for(:compiled, game, rooms: {})
    rom = VBlank.game("PICK COST", consoles: %i[gba gbc], &block).build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
    # The cartridge in banks of 16 KB, each without the bytes past its last written one.
    rom.bytes.b.scan(/.{1,16384}/mn).sum { |bank| bank.sub(/\xFF+\z/n, "").bytesize }
  end
end
