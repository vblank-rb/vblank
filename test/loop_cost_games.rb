# frozen_string_literal: true

require "stringio"

# What a turn of a loop costs, for each console's own cost test. A routine called once a pass goes
# round a loop of 64 turns, against the same routine going round 32, so what the two differ by is 32
# turns and nothing else: the call, the setting up and the end are the same in both. The loop is a
# `repeat` or a game's `while i < n` with `i += 1` last (a counted while, LoopForm#counted_while),
# and its body sets a variable (:set) or reads a list at the loop's count into one (:read). A search
# reads the list and asks whether to `break` (:break) or to go to its `next` round (:next) on an
# item no slot holds, so every turn is made and asks. A `repeat` works four numbers out from its count
# each turn (:repeat_steps); a Ruby `times` on a plain number writes the same four out once a round
# while building (:steps, PlainRuby::Counts), which is never slower than the loop.
module LoopCostGames
  # The loops measured: how each is written, and what its body does.
  LOOPS = %i[repeat_set repeat_read while_set while_read while_break while_next steps repeat_steps].freeze

  # The turns of the longer loop and of the shorter.
  MORE_TURNS = 64
  FEWER_TURNS = 32

  # The game for +console+ whose loop is +loop+, going round +turns+ times a pass.
  def self.game(console, loop, turns)
    VBlank.game("LOOP #{loop} #{turns}", consoles: [console]) do
      words = list :words, capacity: 64, full_of: 1
      screen :tiled
      image(:floor, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :floor
      background :field, tiles: :set, map: Array.new(28) { "#" * 32 }
      i = 0
      s = 0
      c = 0
      rounds = turns
      # Each loop is its own routine, chosen while the game is built.
      case loop
      when :repeat_set
        func(:go_round) { repeat(rounds) { c = 1 } }
      when :repeat_read
        func(:go_round) { repeat(rounds) { |k| s = words[k] } }
      when :while_set
        func(:go_round) do
          i = 0
          while i < rounds
            c = 1
            i += 1
          end
        end
      when :while_read
        func(:go_round) do
          i = 0
          while i < rounds
            s = words[i]
            i += 1
          end
        end
      when :while_break
        func(:go_round) do
          i = 0
          while i < rounds
            break if words[i] == 2

            c = 1
            i += 1
          end
        end
      when :while_next
        func(:go_round) do
          i = 0
          while i < rounds
            s = words[i]
            i += 1
            next if s == 2

            c = 1
          end
        end
      when :repeat_steps
        func(:go_round) do
          repeat(rounds) do |k|
            s += (k * 3) + 1
            c += (k * 5) + 2
            i ^= k + 7
            s += 100 - k
          end
        end
      when :steps
        func(:go_round) do
          rounds.times do |k|
            s += (k * 3) + 1
            c += (k * 5) + 2
            i ^= k + 7
            s += 100 - k
          end
        end
      end
      game_loop do
        call :go_round
        c += s
      end
    end
  end

  # The share of a frame +console+ spends awake running +game+.
  def self.awake_share(console, game)
    rom = game.build_rom(console: console, out: StringIO.new, err: StringIO.new, profile: false)
    1 - rom.profile(out: StringIO.new, settle: 10, frames: 30).idle_share
  end

  # What one turn of +loop+ costs on +console+, in the console's +frame_cycles+ a frame.
  # +more+ and +fewer+ are the turns of the two games: a console whose profile cannot resolve the few cycles
  # 32 turns of a short body add gives them wider apart.
  def self.cycles_a_turn(console, loop, frame_cycles, more: MORE_TURNS, fewer: FEWER_TURNS)
    share_more = awake_share(console, game(console, loop, more))
    share_fewer = awake_share(console, game(console, loop, fewer))
    (share_more - share_fewer) * frame_cycles / (more - fewer)
  end
end
