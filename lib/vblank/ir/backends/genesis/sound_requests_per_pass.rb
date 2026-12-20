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
          # The most waves one wake can take beside a song's tick, whose cost is held to
          # Runtime::ClockDriver::COMPILE_TICK_P95_TSTATES. A wave is one request, taken and
          # logged in one step. Measured with the checked run: eight waves in a wake are on time
          # and nine are late (three a pass at 25 wakes a second, five at 50, ten at 100).
          #
          # Past it the build refuses rather than lets the rest wait a wake: the wave voice sounds
          # only the last wave a wake takes, so more than eight in a wake is not heard, and a
          # retail driver hands its sound processor one number a frame.
          MOST_WAVES_A_WAKE = 8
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
