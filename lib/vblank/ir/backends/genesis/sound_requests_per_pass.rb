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
          # A batch's tag and the number of commands.
          BATCH_HEADER_BYTES = 2

          #
          # +left_over+ is the bytes of a batch a wake may leave in the ring (a wave's requests,
          # Runtime::ClockDriver#emit_take_batches), which the waiting batches have no room for.
          def self.most_allowed(batches_waiting, left_over: 0)
            (((MOST_BATCH_BYTES - left_over) / batches_waiting) - BATCH_HEADER_BYTES) / Runtime::ClockDriver::COMMAND_BYTES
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
            else run_all(node.children, running + @cost.call(node), calling)
            end
          end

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
            turns = node.count
            return once unless turns.is_a?(Integer) && turns > 1 && once >= running && node.children.none? { |child| child.each.any? { |inner| inner.kind == :wait_vblank } }

            running + ((once - running) * turns)
          end
        end
      end
    end
  end
end
