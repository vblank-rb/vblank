# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        #
        #
        # ### Why it is counted
        #
        #
        #
        #
        #
        # ### How it is counted
        #
        #
        class SoundRequestsPerPass
          # What a ring holds, less the byte that tells a full ring from an empty one.
          MOST_BATCH_BYTES = 255
          # What the requests a wake takes cost the Z80 before and beside a wave's writes, in
          # T-states, measured with the checked run on a song's tick wake (the figures are the
          # difference of the longest wake against a wake with none of the request):
          #
          # - EFFECT_ASK_TSTATES: a sound effect asked for, which the 68000 sent as its number
          #   (Runtime::Wakes#emit_effect_number), so the Z80 reads nothing for it. The effect's
          #   start, about 5,700 T-states, follows the wave's flush in the wake and delays only the
          #   effect's own first writes;
          # - WAVE_TSTATES: a wave taken (its row noted and its log entry made); the wake writes the
          #   last one's registers once, so more waves in a wake add only this;
          # - WAVE_FLUSH_TSTATES: that one write of the wave's eight registers;
          # - WAVE_AFTER_EFFECT_TSTATES: what the wave's write adds when an effect started in the
          #   wake, which has its note's writes after the wave's and the cartridge's window to
          #   show again.
          #
          # A wake with a wave is held to WAKE_BUDGET_TSTATES of these (#wave_wake_cost): over it a
          # wave's key-on, or the loudness of a voice an effect starts, comes later than a retail
          # sound driver takes (nine waves a wake, or one wave beside an effect). The build refuses
          # past the budget rather than let the rest wait for a wake: the wave voice sounds only the
          # last wave a wake takes, and a retail driver hands its sound processor one number a
          # frame. A game with effects and no wave is not counted here.
          EFFECT_ASK_TSTATES = 510
          WAVE_TSTATES = 421
          WAVE_FLUSH_TSTATES = 1_223
          WAVE_AFTER_EFFECT_TSTATES = 2_300
          WAKE_BUDGET_TSTATES = 5_000
          # The longest wake of a game with a recorded song part that starts a sound effect and
          # makes a `beep` or a `noise` on the pass the song begins a recorded note, measured in
          # the emulator at 25, 50 and 100 wakes a second over every pass (the beep's wake is
          # slightly shorter than the noise's). The build refuses a game that can ask both in one
          # pass: the wake is held to Runtime::ClockDriver::COMPILE_TICK_P95_TSTATES.
          EFFECT_WITH_OWN_SOUND_RECORDED_WAKE_TSTATES = 16_800
          # The most passes a wake may take the requests of, and be inside that time when one has an
          # effect and the next a `beep` or `noise`: measured over every pass the song's recorded
          # notes start on, a wake of two passes is 15,361 T-states at 50 wakes a second and a wake
          # of three, at 25, 17,037.
          MOST_PASSES_FOR_EFFECT_BESIDE_OWN_SOUND = 2

          # What a wake takes of a pass that asks +waves+ waves and +effects+ sound effects, with
          # +batches_waiting+ passes' batches waiting for it.
          def self.wave_wake_cost(waves:, effects:, batches_waiting:)
            return 0 if waves.zero?

            (batches_waiting * ((EFFECT_ASK_TSTATES * effects) + (WAVE_TSTATES * waves))) +
              WAVE_FLUSH_TSTATES + (effects.positive? ? WAVE_AFTER_EFFECT_TSTATES : 0)
          end
          # A batch's tag and the number of commands.
          BATCH_HEADER_BYTES = 2

          #
          def self.most_allowed(batches_waiting)
            ((MOST_BATCH_BYTES / batches_waiting) - BATCH_HEADER_BYTES) / Runtime::ClockDriver::COMMAND_BYTES
          end

          #
          def self.batches_waiting(wake_lines, frame_lines) = (wake_lines / frame_lines).floor + 1

          def initialize(program, &cost)
            @cost = cost
            @routines = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
            @program = program
            @most = 0
          end

          def most_asked
            @most = 0
            ended = run_all(@program.children, 0, [])
            [@most, ended].max
          end

          private

          #
          def run_all(nodes, running, calling)
            nodes.reduce(running) { |so_far, node| run(node, so_far, calling) }
          end

          def run(node, running, calling)
            case node.kind
            when :func then running
            when :wait_vblank
              @most = [@most, running].max
              0
            when :if then [run_all(node.children, running, calling), node.else ? run_all(node.else.children, running, calling) : running].max
            when :call, :call_one_of, :case then called(node, running, calling)
            when :repeat then repeated(node, running, calling)
            when :loop, :while then looped(node, running + @cost.call(node), calling)
            else run_all(node.children, running + @cost.call(node), calling)
            end
          end

          # A loop with a wait in its body: what follows the wait and what comes before the next
          # wait fall in one pass, so the body is walked twice, the second time from where the
          # first ended.
          def looped(node, running, calling)
            once = run_all(node.children, running, calling)
            return once unless waits?(node)

            run_all(node.children, once, calling)
          end

          def waits?(node) = node.children.any? { |child| child.each.any? { |inner| inner.kind == :wait_vblank } }

          def called(node, running, calling)
            ended = node.callees.filter_map do |name|
              next if calling.include?(name) || !@routines.key?(name)

              run_all(@routines.fetch(name).children, running, calling + [name])
            end
            (ended + [running]).max
          end

          #
          def repeated(node, running, calling)
            once = run_all(node.children, running, calling)
            turns = node.count.kind == :int ? node.count.value : nil
            return looped(node, running, calling) if waits?(node)
            return once unless turns.is_a?(Integer) && turns > 1 && once >= running

            running + ((once - running) * turns)
          end
        end
      end
    end
  end
end
