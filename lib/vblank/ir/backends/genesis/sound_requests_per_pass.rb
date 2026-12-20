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

          # The bytes of a wave's requests that can wait in the ring beside the batches: what a wake
          # leaves of them (Runtime::ClockPlayer::PAIRS_A_WAKE) and what one pass adds.
          def self.wave_bytes_left_over(wave_requests_a_pass)
            (Runtime::ClockPlayer::PAIRS_A_WAKE + wave_requests_a_pass) * Runtime::ClockDriver::COMMAND_BYTES
          end

          # How many of a wave's write requests the wakes between two passes carry out, at worst, as
          # an exact fraction: a wake carries PAIRS_A_WAKE of them.
          def self.wave_requests_carried_per_pass(wake_lines, frame_lines) = Runtime::ClockPlayer::PAIRS_A_WAKE * frame_lines / wake_lines.to_r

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

          # What the game's loop asks on each pass on average, counting only what it asks whenever
          # it runs, as an exact fraction: what a test, a case or a one-off timer guards is a burst
          # (#most_asked), not a rate. A statement in `every(period)` counts a period-th of itself,
          # in a counted loop as many times as the loop counts, and in a routine the loop calls
          # once, its own. Waves are what it is for: the rate the wakes must carry.
          def per_pass_rate
            @program.children.select { |node| node.kind == :loop }.map do |loop_node|
              asked, passes = steady(loop_node.children, [])
              asked / [passes, 1].max
            end.max || 0r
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

          # [what +nodes+ ask on each run of the code around them, the passes (waits) they take].
          def steady(nodes, calling)
            nodes.reduce([0r, 0]) do |(asked, waits), node|
              more_asked, more_waits = steady_node(node, calling)
              [asked + more_asked, waits + more_waits]
            end
          end

          def steady_node(node, calling)
            case node.kind
            when :func, :if, :case, :call_one_of, :after then [0r, 0]
            when :wait_vblank then [0r, 1]
            when :every
              asked, = steady(node.children, calling)
              [asked / node.period, 0]
            when :repeat
              asked, waits = steady(node.children, calling)
              turns = node.count.kind == :int ? node.count.value : 1
              [asked * turns, waits * turns]
            when :call
              callee = node.callees.first
              return [0r, 0] if node.callees.size != 1 || calling.include?(callee) || !@routines.key?(callee)

              steady(@routines.fetch(callee).children, calling + [callee])
            else
              asked, waits = steady(node.children, calling)
              [asked + @cost.call(node), waits]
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
